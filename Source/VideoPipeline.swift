import Foundation
import AVFoundation
import CoreImage
import AppKit

final class LiveGrade: @unchecked Sendable {
 private let lock=NSLock();private var value:Grade;private var original=false;private var split:Double?
 let filmCache=PreviewFilmCache()
 init(_ g:Grade){value=g}
 func update(_ grade:Grade,bypass:Bool,split:Double?){lock.lock();value=grade;original=bypass;self.split=split;lock.unlock()}
 func snapshot()->(Grade,Bool,Double?){lock.lock();defer{lock.unlock()};return (value,original,split)}
 func set(_ g:Grade,bypass:Bool){lock.lock();value=g;original=bypass;lock.unlock()}
 func setSplit(_ fraction:Double?){lock.lock();split=fraction;lock.unlock()}
 func readSplit()->Double?{lock.lock();defer{lock.unlock()};return split}
 func read()->(Grade,Bool){lock.lock();defer{lock.unlock()};return(value,original)}
}
final class FilmInstruction:NSObject,AVVideoCompositionInstructionProtocol {
 let timeRange:CMTimeRange;let trackID:CMPersistentTrackID;let transform:CGAffineTransform
 let state:LiveGrade;let seed:UInt64;let preview:Double;let output:String
 var enablePostProcessing:Bool{false};var containsTweening:Bool{true}
 var requiredSourceTrackIDs:[NSValue]?{[NSNumber(value:trackID)]};var passthroughTrackID:CMPersistentTrackID{kCMPersistentTrackID_Invalid}
 init(asset:AVAsset,track:AVAssetTrack,state:LiveGrade,seed:UInt64,preview:Double,output:String="sdr"){timeRange=CMTimeRange(start:.zero,duration:asset.duration);trackID=track.trackID;transform=track.preferredTransform;self.state=state;self.seed=seed;self.preview=preview;self.output=output}
}
final class FilmCompositor:NSObject,AVVideoCompositing {
 let queue=DispatchQueue(label:"studio.sansanye.film.compositor",qos:.userInteractive)
 let stateLock=NSLock();var generation=0
 var sourcePixelBufferAttributes:[String:Any]?{[kCVPixelBufferPixelFormatTypeKey as String:[kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,kCVPixelFormatType_422YpCbCr10,kCVPixelFormatType_422YpCbCr8,kCVPixelFormatType_64RGBAHalf,kCVPixelFormatType_32BGRA],kCVPixelBufferMetalCompatibilityKey as String:true]}
 var requiredPixelBufferAttributesForRenderContext:[String:Any]{[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_64RGBAHalf,kCVPixelBufferMetalCompatibilityKey as String:true]}
 var supportsWideColorSourceFrames:Bool{true};var supportsHDRSourceFrames:Bool{true};var canConformColorOfSourceFrames:Bool{false}
 func renderContextChanged(_ newRenderContext:AVVideoCompositionRenderContext){}
 func startRequest(_ request:AVAsynchronousVideoCompositionRequest){
  stateLock.lock();let token=generation;stateLock.unlock()
  queue.async { autoreleasepool {
   self.stateLock.lock();let cancelled=token != self.generation;self.stateLock.unlock()
   if cancelled{request.finishCancelledRequest();return}
   guard let i=request.videoCompositionInstruction as? FilmInstruction,let source=request.sourceFrame(byTrackID:i.trackID),let dest=request.renderContext.newPixelBuffer() else{request.finish(with:LabError(message:"无法取得视频帧缓冲"));return}
   let (g,original,splitPosition)=i.state.snapshot()
   do {
    var image=ColorPipeline.shared.decode(source,grade:g).transformed(by:i.transform)
    image=image.transformed(by:CGAffineTransform(translationX:-image.extent.minX,y:-image.extent.minY))
    let raw=image
    let r=FilmRenderer.shared
    image=try r.render(image,grade:g,time:request.compositionTime.seconds,seed:i.seed,maxEdge:i.preview,bypass:original,previewCache:i.preview>0 ? i.state.filmCache:nil)
    self.stateLock.lock();let stale=token != self.generation;self.stateLock.unlock()
    if stale{request.finishCancelledRequest();return}
    image=FrameLayout.apply(image,grade:g,size:request.renderContext.size)
    var viewing=g;if original{viewing.filmEnabled=false}
    image=ColorPipeline.shared.encode(image,grade:viewing,output:i.output)
    if i.preview>0,let split=splitPosition,!original{
     var originalGrade=g;originalGrade.filmEnabled=false
     let plain=ColorPipeline.shared.encode(FrameLayout.apply(CropGeometry.apply(raw,grade:g),grade:g,size:request.renderContext.size),grade:originalGrade,output:i.output)
     let rect=CGRect(x:0,y:0,width:request.renderContext.size.width*split,height:request.renderContext.size.height)
     image=plain.cropped(to:rect).composited(over:image)
    }
    r.context.render(image,to:dest,bounds:CGRect(origin:.zero,size:request.renderContext.size),colorSpace:nil)
    let tag=ColorPipeline.tags(i.output)
    CVBufferSetAttachment(dest,kCVImageBufferColorPrimariesKey,tag.0 as CFString,.shouldPropagate)
    CVBufferSetAttachment(dest,kCVImageBufferTransferFunctionKey,tag.1 as CFString,.shouldPropagate)
    CVBufferSetAttachment(dest,kCVImageBufferYCbCrMatrixKey,tag.2 as CFString,.shouldPropagate)
    request.finish(withComposedVideoFrame:dest)
   }catch{request.finish(with:error)}
  }}
 }
 func cancelAllPendingVideoCompositionRequests(){stateLock.lock();generation+=1;stateLock.unlock();queue.sync{}}
}
struct FrameLayout {
 static let aspects:[(String,String,Double)]=[("source","原始",0),("16:9","16:9",16.0/9),("1.85:1","1.85:1",1.85),("2:1","2:1",2),("2.39:1","2.39:1",2.39),("4:3","4:3",4.0/3),("3:2","3:2",1.5),("1:1","1:1",1),("9:16","9:16",9.0/16),("3:4","3:4",0.75),("2:3","2:3",2.0/3),("4:5","4:5",0.8)]
 static let styles:[(String,String)]=[("none","无边框"),("negative","真实胶片片边"),("film35","装饰齿孔（旧版）"),("cinema","电影黑框"),("paper","相纸白边"),("instant","拍立得")]
 static func size(source:CGSize,grade:Grade,maxEdge:Double=0)->CGSize {
  let ratio=aspects.first{$0.0==grade.aspect}?.2 ?? 0
  var w=source.width,h=source.height
  if grade.advanced.quarterTurns % 2 != 0 {swap(&w,&h)}
  if grade.crop.enabled{w*=grade.crop.width;h*=grade.crop.height}
  if ratio>0 && !grade.crop.enabled {if w/h>ratio{w=h*ratio}else{h=w/ratio}}
  if maxEdge>0{let s=min(1,maxEdge/max(w,h));w*=s;h*=s}
  let epsilon=grade.crop.enabled ? 0.0000001:0
  return CGSize(width:max(2,floor((w+epsilon)/2)*2),height:max(2,floor((h+epsilon)/2)*2))
 }
 static func apply(_ image:CIImage,grade:Grade,size:CGSize)->CIImage {
  var image=image
  if !grade.crop.active{
  if grade.advanced.flipH{image=image.oriented(.upMirrored)}
  if grade.advanced.flipV{image=image.oriented(.downMirrored)}
  for _ in 0..<max(0,grade.advanced.quarterTurns % 4){image=image.oriented(.right)}
  }
  let bounds=CGRect(origin:.zero,size:size)
  let border=["none","negative"].contains(grade.frameStyle) ? 0:min(size.width,size.height)*grade.frameWidth
  var inner=bounds.insetBy(dx:border,dy:border)
  if grade.frameStyle=="instant"{inner.origin.y+=border*1.8;inner.size.height-=border*1.8}
  let scale=grade.fillFrame && grade.frameStyle != "negative" ? max(inner.width/image.extent.width,inner.height/image.extent.height):min(inner.width/image.extent.width,inner.height/image.extent.height)
  var picture=image.transformed(by:CGAffineTransform(translationX:-image.extent.minX,y:-image.extent.minY)).transformed(by:CGAffineTransform(scaleX:scale,y:scale))
  picture=picture.transformed(by:CGAffineTransform(translationX:inner.midX-picture.extent.midX+(inner.width-picture.extent.width)*grade.advanced.cropX/2,y:inner.midY-picture.extent.midY+(inner.height-picture.extent.height)*grade.advanced.cropY/2)).cropped(to:inner)
  let white=grade.frameStyle=="paper" || grade.frameStyle=="instant"
  let base=CIImage(color:white ? CIColor(red:0.92,green:0.9,blue:0.84):CIColor(red:0.008,green:0.007,blue:0.006)).cropped(to:bounds)
  var result=picture.composited(over:base)
  if grade.frameStyle=="film35",border>1{
   let hole=border*0.4,spacing=border*1.25
   for j in 0..<Int(size.height/spacing){let y=CGFloat(j)*spacing+spacing*0.3;for x in [border*0.26,size.width-border*0.66]{let rect=CGRect(x:x,y:y,width:hole,height:hole*0.72);let patch=CIImage(color:CIColor(red:0.75,green:0.65,blue:0.42)).cropped(to:rect);result=patch.composited(over:result)}}
  }
  return result.cropped(to:bounds)
 }
}
struct RawFrame: @unchecked Sendable {let buffer:CVPixelBuffer;let transform:CGAffineTransform;let seconds:Double}
struct FrameReader {
 static func read(_ url:URL,seconds:Double)throws->RawFrame{
  let asset=AVURLAsset(url:url);guard let track=asset.tracks(withMediaType:.video).first else{throw LabError(message:"没有视频轨道")}
  let reader=try AVAssetReader(asset:asset)
  let output=AVAssetReaderTrackOutput(track:track,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange]);output.alwaysCopiesSampleData=false
  reader.add(output);reader.timeRange=CMTimeRange(start:CMTime(seconds:max(0,min(seconds,asset.duration.seconds-0.04)),preferredTimescale:60000),duration:CMTime(seconds:1,preferredTimescale:600))
  guard reader.startReading(),let sample=output.copyNextSampleBuffer(),let buffer=CMSampleBufferGetImageBuffer(sample) else{throw reader.error ?? LabError(message:"读取预览帧失败")}
  reader.cancelReading();return RawFrame(buffer:buffer,transform:track.preferredTransform,seconds:CMSampleBufferGetPresentationTimeStamp(sample).seconds)
 }
 static func image(_ frame:RawFrame,grade:Grade)->CIImage{let image=ColorPipeline.shared.decode(frame.buffer,grade:grade).transformed(by:frame.transform);return image.transformed(by:CGAffineTransform(translationX:-image.extent.minX,y:-image.extent.minY))}
}
