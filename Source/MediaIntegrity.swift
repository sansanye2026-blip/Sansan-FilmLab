import Foundation
import AVFoundation

struct TrackSpan:Codable {
 var start:Double;var end:Double;var sampleRate:Double
}
struct MediaTiming {
 var videoStart:CMTime;var videoEnd:CMTime;var assetEnd:CMTime
 var points:[CMTime];var audio:[TrackSpan]
 var tick:Double;var size:CGSize
 static func read(_ url:URL,cancellation:MuxCancellation=MuxCancellation())throws->MediaTiming {
  let a=AVURLAsset(url:url)
  guard let v=a.tracks(withMediaType:.video).first else{throw LabError(message:"没有视频轨道：\(url.lastPathComponent)")}
  let reader=try AVAssetReader(asset:a),out=AVAssetReaderTrackOutput(track:v,outputSettings:nil);out.alwaysCopiesSampleData=false
  reader.add(out);guard reader.startReading() else{throw reader.error ?? LabError(message:"无法读取视频时间戳")}
  defer{reader.cancelReading()}
  var points=[CMTime]();points.reserveCapacity(Int(min(200000,max(0,a.duration.seconds*max(1,Double(v.nominalFrameRate))))))
  while true {
   if cancellation.cancelled{throw LabError(message:"已取消")}
   let entry:CMTime?=autoreleasepool{guard let s=out.copyNextSampleBuffer() else{return nil};return CMSampleBufferGetNumSamples(s)>0 ? CMSampleBufferGetOutputPresentationTimeStamp(s):.invalid}
   guard let entry else{break};if entry.isNumeric{points.append(entry)}
  }
  guard reader.status == .completed,!points.isEmpty else{throw reader.error ?? LabError(message:"视频时间戳读取不完整：\(url.lastPathComponent)")}
  points.sort{CMTimeCompare($0,$1)<0}
  let audio=a.tracks(withMediaType:.audio).map{t ->TrackSpan in
   let rate=t.formatDescriptions.first.flatMap{CMAudioFormatDescriptionGetStreamBasicDescription($0 as! CMFormatDescription)}?.pointee.mSampleRate ?? 48000
   return TrackSpan(start:t.timeRange.start.seconds,end:CMTimeRangeGetEnd(t.timeRange).seconds,sampleRate:rate)
  }
  let rect=CGRect(origin:.zero,size:v.naturalSize).applying(v.preferredTransform)
  return MediaTiming(videoStart:v.timeRange.start,videoEnd:CMTimeRangeGetEnd(v.timeRange),assetEnd:a.duration,points:points,audio:audio,tick:max(1/Double(max(1,v.naturalTimeScale)),1/Double(max(1,v.timeRange.duration.timescale))),size:CGSize(width:abs(rect.width),height:abs(rect.height)))
 }
}
struct IntegrityReport:Codable {
 var sourceFrames:Int;var outputFrames:Int;var sourceVideoEnd:Double;var outputVideoEnd:Double
 var maxTimestampError:Double;var audioTracks:Int;var terminalHoldRepaired:Bool
}
enum MediaIntegrity {
 static func compare(_ a:MediaTiming,_ b:MediaTiming,name:String,allowTerminalHold:Bool=false)throws->IntegrityReport {
  let tolerance=max(a.tick,b.tick)+0.00001
  guard a.points.count==b.points.count else{throw LabError(message:"\(name)：视频帧数不一致（原片\(a.points.count)，输出\(b.points.count)），未交接此文件")}
  var maxError=0.0
  for (i,pair) in zip(a.points,b.points).enumerated(){let delta=abs(CMTimeSubtract(pair.0,pair.1).seconds);maxError=max(maxError,delta);if delta>tolerance{throw LabError(message:String(format:"%@：第%d帧时间戳不一致（差%.6f秒），未交接此文件",name,i+1,delta))}}
  guard abs(a.videoStart.seconds-b.videoStart.seconds)<=tolerance else{throw LabError(message:"\(name)：视频起点改变")}
  let delta=b.videoEnd.seconds-a.videoEnd.seconds
  // Export sessions may stretch the terminal sample to the audio/asset end,
  // or count its final presentation interval twice on reordered VFR input.
  // All sample timestamps/counts must already match; allow at most ONE
  // source terminal interval beyond the original range, then trim the
  // container and require the original strict comparison to pass.
  let terminalInterval=max(0,a.videoEnd.seconds-(a.points.last?.seconds ?? a.videoEnd.seconds))
  let expectedWriterEnd=max(a.assetEnd.seconds,a.videoEnd.seconds+terminalInterval)
  let terminalHold=delta>tolerance && b.videoEnd.seconds<=expectedWriterEnd+tolerance
  guard abs(delta)<=tolerance || (allowTerminalHold && terminalHold) else{throw LabError(message:String(format:"%@：视频结束时间不一致（原片%.6f秒，输出%.6f秒）",name,a.videoEnd.seconds,b.videoEnd.seconds))}
  guard a.audio.count==b.audio.count else{throw LabError(message:"\(name)：音轨数量改变（\(a.audio.count) → \(b.audio.count)）")}
  for (x,y) in zip(a.audio,b.audio){let audioTolerance=max(1024/max(1,x.sampleRate),1024/max(1,y.sampleRate))+0.001
   guard abs(x.start-y.start)<=audioTolerance,abs(x.end-y.end)<=audioTolerance else{throw LabError(message:"\(name)：音频起止时间改变")}
  }
  return IntegrityReport(sourceFrames:a.points.count,outputFrames:b.points.count,sourceVideoEnd:a.videoEnd.seconds,outputVideoEnd:b.videoEnd.seconds,maxTimestampError:maxError,audioTracks:b.audio.count,terminalHoldRepaired:false)
 }
 static func finish(source:URL,rendered:URL,remux:URL,timecode:CMTime?,cancellation:MuxCancellation) async throws->IntegrityReport {
  try await Task.detached(priority:.utility){
   let a=try MediaTiming.read(source,cancellation:cancellation),b=try MediaTiming.read(rendered,cancellation:cancellation)
   var report=try compare(a,b,name:source.lastPathComponent,allowTerminalHold:true)
   let repair=b.videoEnd.seconds-a.videoEnd.seconds>max(a.tick,b.tick)+0.00001
   if repair || (timecode.map{abs($0.seconds)>0.00001} ?? false){
    if timecode.map({abs($0.seconds)>0.00001}) ?? false {
     try await TimecodeMuxer.add(input:rendered,output:remux,start:timecode,cancellation:cancellation)
    }else{try FileManager.default.copyItem(at:rendered,to:remux)}
    if repair{try MovieTimingRepair.trimVideoEnd(remux,to:a.videoEnd)}
    if cancellation.cancelled{throw LabError(message:"已取消")}
    let fixed=try MediaTiming.read(remux,cancellation:cancellation)
    report=try compare(a,fixed,name:source.lastPathComponent);report.terminalHoldRepaired=repair
    try FileManager.default.removeItem(at:rendered);try FileManager.default.moveItem(at:remux,to:rendered)
   }
   return report
  }.value
 }
}
