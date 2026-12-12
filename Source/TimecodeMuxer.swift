import Foundation
import AVFoundation

final class MuxCancellation:@unchecked Sendable {private let lock=NSLock();private var value=false;func set(_ value:Bool){lock.lock();self.value=value;lock.unlock()};var cancelled:Bool{lock.lock();defer{lock.unlock()};return value}}

// Add source timecode without decoding or re-encoding the rendered picture/audio.
enum TimecodeMuxer {
 static func read(_ asset:AVAsset)throws->CMTime {
  guard let track=asset.tracks(withMediaType:.timecode).first else{return .zero}
  let reader=try AVAssetReader(asset:asset),out=AVAssetReaderTrackOutput(track:track,outputSettings:nil);reader.add(out)
  guard reader.startReading() else{throw reader.error ?? LabError(message:"无法读取源时码")}
  defer{reader.cancelReading()}
  var actual:CMSampleBuffer?
  while let next=out.copyNextSampleBuffer(){if CMSampleBufferGetNumSamples(next)>0,CMSampleBufferGetDataBuffer(next) != nil{actual=next;break}}
  guard let sample=actual,let data=CMSampleBufferGetDataBuffer(sample),let desc=CMSampleBufferGetFormatDescription(sample) else{throw LabError(message:"时码轨道没有有效采样")}
  let size=CMBlockBufferGetDataLength(data);var bytes=[UInt8](repeating:0,count:size)
  guard CMBlockBufferCopyDataBytes(data,atOffset:0,dataLength:size,destination:&bytes)==noErr else{throw LabError(message:"无法读取源时码")}
  let count:Int64
  if size==4{count=Int64(Int32(bitPattern:bytes.reduce(UInt32(0)){($0<<8)|UInt32($1)}))}
  else if size==8{count=Int64(bitPattern:bytes.reduce(UInt64(0)){($0<<8)|UInt64($1)})}else{throw LabError(message:"不支持的源时码格式")}
  return CMTimeMultiplyByFloat64(CMTimeCodeFormatDescriptionGetFrameDuration(desc),multiplier:Double(count))
 }
 static func add(input:URL,output:URL,start:CMTime?,cancellation:MuxCancellation=MuxCancellation()) async throws {
  let asset=AVURLAsset(url:input),duration=try await asset.load(.duration)
  guard let video=try await asset.loadTracks(withMediaType:.video).first else{throw LabError(message:"时码封装没有视频")}
  let fd=try await video.load(.minFrameDuration)
  guard fd.isNumeric,fd.seconds>0,start?.isNumeric ?? true,(start?.seconds ?? 0)>=0 else{throw LabError(message:"时码或帧率无效")}
  let frame=Int64(((start?.seconds ?? 0)/fd.seconds).rounded());guard frame<=Int64(Int32.max) else{throw LabError(message:"时码超过支持范围")}
  let reader=try AVAssetReader(asset:asset),writer=try AVAssetWriter(outputURL:output,fileType:input.pathExtension.lowercased()=="mp4" && start==nil ? .mp4:.mov)
  writer.metadata=asset.metadata
  var desc:CMTimeCodeFormatDescription?
  guard CMTimeCodeFormatDescriptionCreate(allocator:kCFAllocatorDefault,timeCodeFormatType:kCMTimeCodeFormatType_TimeCode32,frameDuration:fd,frameQuanta:UInt32((1/fd.seconds).rounded()),flags:0,extensions:nil,formatDescriptionOut:&desc)==noErr,let desc else{throw LabError(message:"创建时码格式失败")}
  let tc=AVAssetWriterInput(mediaType:.timecode,outputSettings:nil,sourceFormatHint:desc);if start != nil{writer.add(tc)}
  var pairs=[(AVAssetReaderTrackOutput,AVAssetWriterInput)]()
  for track in asset.tracks where track.mediaType == .video || track.mediaType == .audio {
   let out=AVAssetReaderTrackOutput(track:track,outputSettings:nil);out.alwaysCopiesSampleData=false
   let hint=track.formatDescriptions.first.map{$0 as! CMFormatDescription}
   let dest=AVAssetWriterInput(mediaType:track.mediaType,outputSettings:nil,sourceFormatHint:hint);dest.expectsMediaDataInRealTime=false
   if track.mediaType == .video{dest.transform=track.preferredTransform;if start != nil{dest.addTrackAssociation(withTrackOf:tc,type:AVAssetTrack.AssociationType.timecode.rawValue)}}
   guard reader.canAdd(out),writer.canAdd(dest) else{throw LabError(message:"无法保留输出媒体轨道")};reader.add(out);writer.add(dest);pairs.append((out,dest))
  }
  guard writer.startWriting(),reader.startReading() else{throw writer.error ?? reader.error ?? LabError(message:"时码封装启动失败")};writer.startSession(atSourceTime:.zero)
  if start != nil{
  var buffer:CMBlockBuffer?;var number=Int32(frame).bigEndian
  guard CMBlockBufferCreateWithMemoryBlock(allocator:kCFAllocatorDefault,memoryBlock:nil,blockLength:4,blockAllocator:kCFAllocatorDefault,customBlockSource:nil,offsetToData:0,dataLength:4,flags:0,blockBufferOut:&buffer)==noErr,let buffer else{throw LabError(message:"时码缓冲失败")}
  _=withUnsafeBytes(of:&number){CMBlockBufferReplaceDataBytes(with:$0.baseAddress!,blockBuffer:buffer,offsetIntoDestination:0,dataLength:4)}
  var timing=CMSampleTimingInfo(duration:duration,presentationTimeStamp:.zero,decodeTimeStamp:.invalid),sample:CMSampleBuffer?;var sampleSize=4
  guard CMSampleBufferCreateReady(allocator:kCFAllocatorDefault,dataBuffer:buffer,formatDescription:desc,sampleCount:1,sampleTimingEntryCount:1,sampleTimingArray:&timing,sampleSizeEntryCount:1,sampleSizeArray:&sampleSize,sampleBufferOut:&sample)==noErr,let sample,tc.append(sample) else{writer.cancelWriting();throw writer.error ?? LabError(message:"写入时码失败")};tc.markAsFinished()
  }
  await withCheckedContinuation{(continuation:CheckedContinuation<Void,Never>) in
   let group=DispatchGroup()
   for (source,destination) in pairs {group.enter();let queue=DispatchQueue(label:"filmlab.timecode."+UUID().uuidString);var done=false;var progressed=Date()
    let watchdog=DispatchSource.makeTimerSource(queue:queue)
    func finish(){guard !done else{return};done=true;watchdog.setEventHandler{};watchdog.cancel();destination.markAsFinished();group.leave()}
    watchdog.schedule(deadline:.now()+1,repeating:1)
    watchdog.setEventHandler{if cancellation.cancelled || writer.status == .failed || writer.status == .cancelled || Date().timeIntervalSince(progressed)>120{reader.cancelReading();finish()}}
    watchdog.resume()
    destination.requestMediaDataWhenReady(on:queue){
     guard !done else{return}
     while destination.isReadyForMoreMediaData {
      if cancellation.cancelled{finish();return}
      let appended:Bool=autoreleasepool{
       guard let next=source.copyNextSampleBuffer() else{return false}
       return destination.append(next)
      }
      if !appended{finish();return};progressed=Date()
     }
     if writer.status == .failed || writer.status == .cancelled{finish()}
    }
   }
   group.notify(queue:.global()){continuation.resume()}
  }
  guard reader.status == .completed else{writer.cancelWriting();throw reader.error ?? LabError(message:"媒体轨道复制不完整")}
  await withCheckedContinuation{(c:CheckedContinuation<Void,Never>) in writer.finishWriting{c.resume()}}
  guard writer.status == .completed else{throw writer.error ?? LabError(message:"时码封装失败")}
 }
}
