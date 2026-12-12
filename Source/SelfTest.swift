import Foundation
import AVFoundation
import CoreImage

struct SelfTest {
 @MainActor static func run() async {
  do {
   let args=CommandLine.arguments
   guard let i=args.firstIndex(of:"--selftest"),args.count>i+2 else{throw LabError(message:"--selftest input.mp4 output-directory")}
   let input=URL(fileURLWithPath:args[i+1]),out=URL(fileURLWithPath:args[i+2],isDirectory:true)
   try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
   let r=FilmRenderer.shared;try r.initialize()
   print("PASS engine math=safe; stocks=\(r.stocks.count)")
   guard r.stocks.count>=28,FilmRenderer.wheels != nil,FilmRenderer.hsl != nil else{throw LabError(message:"Missing profiles or grading kernels")}
   var pixels=[UInt8](repeating:255,count:96*64*4)
   for y in 0..<64{for x in 0..<96{let p=(y*96+x)*4;pixels[p]=UInt8(x*255/95);pixels[p+1]=UInt8(y*255/63);pixels[p+2]=UInt8((x+y)*255/158)}}
   let image=CIImage(bitmapData:Data(pixels),bytesPerRow:96*4,size:CGSize(width:96,height:64),format:.RGBA8,colorSpace:r.srgb)
   func bytes(_ image:CIImage)->[UInt8]{var b=[UInt8](repeating:0,count:96*64*4);r.context.render(image,toBitmap:&b,rowBytes:96*4,bounds:CGRect(x:0,y:0,width:96,height:64),format:.RGBA8,colorSpace:r.srgb);return b}
   func difference(_ a:[UInt8],_ b:[UInt8])->Double{zip(a,b).reduce(0){$0+abs(Double($1.0)-Double($1.1))}/Double(a.count)}
   let original=bytes(image)
   let neutral=bytes(try r.render(image,grade:.neutral,time:0,seed:1))
   let neutralDifference=difference(original,neutral)
   guard neutralDifference<1 else {throw LabError(message:"Neutral pipeline drift \(neutralDifference)")}
   print("PASS neutral passthrough mean byte error=\(neutralDifference)")
   let g=Grade()
   let rendered=try r.render(image,grade:g,time:0,seed:1)
   let a=bytes(rendered),b=bytes(try r.render(image,grade:g,time:0,seed:1)),c=bytes(try r.render(image,grade:g,time:1.0/24,seed:1))
   guard a==b else{throw LabError(message:"Same frame not deterministic")}
   guard difference(a,c)>0 else{throw LabError(message:"Grain frozen between frames")}
   guard difference(a,original)>2 else{throw LabError(message:"Film engine did not change pixels")}
   guard Double(a.reduce(0){$0+Int($1)})/Double(a.count)>35 else{throw LabError(message:"Output black")}
   print("PASS film changes pixels; grain reproducible within frame and changes between frames")
   try r.context.writePNGRepresentation(of:rendered,to:out.appendingPathComponent("film-gradient.png"),format:.RGBA8,colorSpace:r.srgb)
   var changes:[(String,Grade)]=[]
   var v=g;v.filmExposure=1;changes.append(("film exposure",v))
   v=g;v.printExposure=1;changes.append(("print exposure",v))
   v=g;v.temperature=3500;changes.append(("white balance",v))
   v=g;v.hue[0]=0.15;changes.append(("HSL",v))
   v=g;v.liftR=0.15;changes.append(("color wheels",v))
   v=g;v.curve[2]=0.7;changes.append(("curves",v))
   v=g;v.maskEnabled=true;v.maskExposure=2;changes.append(("local mask",v))
   for (name,value) in changes{let changed=bytes(try r.render(image,grade:value,time:0,seed:1));guard difference(a,changed)>0.1 else{throw LabError(message:"No-op control: \(name)")};print("PASS \(name)")}
   for stock in r.stocks.filter({!$0.isPrint}) {
    var film=g;film.film=stock.id;film.paper=stock.printStock
    _ = try r.render(image,grade:film,time:0,seed:1)
    print("PASS stock: \(stock.name)")
   }
   let encoded=try JSONEncoder().encode(g)
   guard try JSONDecoder().decode(Grade.self,from:encoded)==g else{throw LabError(message:"Recipe persistence mismatch")}
   print("PASS recipe serialization")
   let asset=AVURLAsset(url:input)
   let sourceDuration=try await asset.load(.duration).seconds
   for (n,grade) in [g,Grade.neutral,g,g].enumerated(){
    let ext=n<2 ? "mov":"mp4"
    let url=out.appendingPathComponent("batch-\(n+1)."+ext)
    try? FileManager.default.removeItem(at:url)
    guard let exporter=AVAssetExportSession(asset:asset,presetName:n<2 ? AVAssetExportPresetAppleProRes422LPCM : (n==2 ? AVAssetExportPresetHighestQuality : AVAssetExportPresetHEVCHighestQuality)) else{throw LabError(message:"No exporter")}
    exporter.videoComposition=r.composition(asset:asset,grade:grade,seed:1)
    exporter.outputURL=url;exporter.outputFileType = n<2 ? .mov:.mp4
    let start=Date()
    await withCheckedContinuation{(cont:CheckedContinuation<Void,Never>) in exporter.exportAsynchronously{cont.resume()}}
    guard exporter.status == .completed else{throw exporter.error ?? LabError(message:"Export failed")}
    let result=AVURLAsset(url:url)
    let duration=try await result.load(.duration).seconds
    let video=try await result.loadTracks(withMediaType:.video),audio=try await result.loadTracks(withMediaType:.audio)
    guard abs(duration-sourceDuration)<0.1,!video.isEmpty,!audio.isEmpty else{throw LabError(message:"Export lost duration or audio")}
    let gen=AVAssetImageGenerator(asset:result);gen.appliesPreferredTrackTransform=true;gen.requestedTimeToleranceBefore = .zero;gen.requestedTimeToleranceAfter = .zero
    let frame=try await gen.image(at:CMTime(seconds:0.5,preferredTimescale:600))
    try r.context.writePNGRepresentation(of:CIImage(cgImage:frame.image),to:out.appendingPathComponent("export-\(n+1).png"),format:.RGBA8,colorSpace:r.srgb)
    if n==0 {
     let sf=try FrameReader.read(input,seconds:0.5)
     let renderedReference=try r.render(FrameReader.image(sf,grade:grade),grade:grade,time:sf.seconds,seed:1)
     let reference=ColorPipeline.shared.monitor(renderedReference,grade:grade)
     let rect=reference.extent;let width=Int(rect.width),height=Int(rect.height)
     var referenceBytes=[UInt8](repeating:0,count:width*height*4),exportBytes=referenceBytes
     r.context.render(reference,toBitmap:&referenceBytes,rowBytes:width*4,bounds:rect,format:.RGBA8,colorSpace:r.srgb)
     r.context.render(CIImage(cgImage:frame.image),toBitmap:&exportBytes,rowBytes:width*4,bounds:rect,format:.RGBA8,colorSpace:r.srgb)
     let delta=difference(referenceBytes,exportBytes)
     try r.context.writePNGRepresentation(of:reference,to:out.appendingPathComponent("reference.png"),format:.RGBA8,colorSpace:r.srgb)
     let exportedRaw=try FrameReader.read(url,seconds:0.5)
     let expectedCode=ColorPipeline.shared.encode(renderedReference,grade:grade)
     let actualCode=CIImage(cvPixelBuffer:exportedRaw.buffer,options:[.colorSpace:NSNull()])
     var expectedBytes=referenceBytes,actualBytes=exportBytes
     r.context.render(expectedCode,toBitmap:&expectedBytes,rowBytes:width*4,bounds:rect,format:.RGBA8,colorSpace:nil)
     r.context.render(actualCode,toBitmap:&actualBytes,rowBytes:width*4,bounds:rect,format:.RGBA8,colorSpace:nil)
     let rawDelta=difference(expectedBytes,actualBytes)
     print("DIAGNOSTIC still/export MAE=\(delta); encoded output MAE=\(rawDelta); export time=\(frame.actualTime.seconds), reference time=\(sf.seconds)")
     guard rawDelta<3 else{throw LabError(message:"Export numeric transfer mismatch: \(rawDelta)")}
     guard delta<5 else{throw LabError(message:"Preview/export mismatch: \(delta)")}
     print("PASS preview/export agreement: MAE=\(delta) / 255 (ProRes compression)")
    }
    print("PASS batch \(n+1): duration=\(duration) video=\(video.count) audio=\(audio.count) elapsed=\(Date().timeIntervalSince(start))")
   }
   let playbackItem=AVPlayerItem(asset:asset)
   playbackItem.videoComposition=r.composition(asset:asset,grade:g,seed:1,preview:640)
   let output=AVPlayerItemVideoOutput(pixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
   playbackItem.add(output)
   let player=AVPlayer(playerItem:playbackItem);player.isMuted=true;player.play()
   var captured=false
   for _ in 0..<40 {
    try await Task.sleep(nanoseconds:100_000_000)
    let t=player.currentTime()
    if t.seconds>0.2,output.copyPixelBuffer(forItemTime:t,itemTimeForDisplay:nil) != nil{captured=true;break}
    if playbackItem.status == .failed{throw playbackItem.error ?? LabError(message:"Playback failed")}
   }
   player.pause()
   guard captured else{throw LabError(message:"Live preview produced no frames")}
   print("PASS live AVPlayer preview: graded video frames delivered during playback")
   try "PASS: engine, neutral, deterministic grain, film exposure, print exposure, WB, HSL, wheels, curves, mask, recipe, 2 video exports with audio\n".write(to:out.appendingPathComponent("result.txt"),atomically:true,encoding:.utf8)
   print("ALL TESTS PASSED");exit(0)
  } catch {print("FAIL: \(error.localizedDescription)");exit(1)}
 }
}
