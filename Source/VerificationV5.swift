import Foundation
import AVFoundation
import Darwin

struct VerificationV5 {
 @MainActor static func run()async {
  do {
   let args=CommandLine.arguments,i=args.firstIndex(of:"--verify-v5")!,mode=args[i+1],input=URL(fileURLWithPath:args[i+2]),out=URL(fileURLWithPath:args[i+3])
   if mode=="encoded"{
    let encoded=URL(fileURLWithPath:args[i+4]),m=try await ExchangeMedia.read(input);var clip=Clip(path:input.path,duration:m.seconds,width:m.width,height:m.height,fps:1/m.frameDuration.seconds)
    if let id=UUID(uuidString:String(encoded.lastPathComponent.prefix(36))){clip.id=id}
    let journal=try ExportJournal(folder:out,clips:[clip],format:"HEVC",roundTrip:false,template:nil)
    let cache=journal.mediaFolder.appendingPathComponent("NeedsReview");try FileManager.default.createDirectory(at:cache,withIntermediateDirectories:true);try FileManager.default.copyItem(at:encoded,to:cache.appendingPathComponent("completed.mp4"));try journal.failed(clip,error:"Recovered complete encode after timing validation",recovery:"completed.mp4")
    let store=LabStore(storageDirectory:out.appendingPathComponent("state"));await store.executeExchange(journal,reveal:false)
    try require(journal.job.completed,"20-minute encoded task recovered, frame/audio validation and XML completed without re-encoding")
   }
   else if mode=="queue"{try await queue(input:input,folder:out)}
   else if mode=="recover"{try await recover(input:input,folder:out,project:URL(fileURLWithPath:args[i+4]))}
   else if mode=="repair"{
    let source=URL(fileURLWithPath:args[i+4]);try? FileManager.default.removeItem(at:out);try FileManager.default.copyItem(at:input,to:out)
    let report=try await MediaIntegrity.finish(source:source,rendered:out,remux:out.deletingLastPathComponent().appendingPathComponent("repair-stage.mov"),timecode:nil,cancellation:MuxCancellation())
    print(String(data:try JSONEncoder().encode(report),encoding:.utf8)!);print("REPAIR PASS")
   }else{
    try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
    let m=try await ExchangeMedia.read(input),store=LabStore(storageDirectory:out.appendingPathComponent("state"))
    var clip=Clip(path:input.path,duration:m.seconds,width:m.width,height:m.height,fps:1/m.frameDuration.seconds);clip.grade=Grade()
    store.clips=[clip];let begin=Date();await store.runExport(targets:[clip],folder:out,format:"HEVC",revealFolder:false)
    guard store.lastOutputs.count==1 else{throw LabError(message:store.errorMessage ?? "Export failed")}
    var usage=rusage();getrusage(RUSAGE_SELF,&usage);print("LONG PASS seconds=\(m.seconds), wall=\(Date().timeIntervalSince(begin)), maxRSS=\(usage.ru_maxrss)")
   };exit(0)
  }catch{print("V5 FAIL: \(error.localizedDescription)");exit(1)}
 }
 static func require(_ value:Bool,_ description:String)throws{guard value else{throw LabError(message:description)};print("PASS " + description);fflush(stdout)}
 @MainActor static func queue(input:URL,folder:URL)async throws {
  let fm=FileManager.default;try fm.createDirectory(at:folder,withIntermediateDirectories:true)
  var clips=[Clip]()
  for i in 1...3{let path=folder.appendingPathComponent("source-\(i).mp4");try fm.copyItem(at:input,to:path);let m=try await ExchangeMedia.read(path);var c=Clip(path:path.path,duration:m.seconds,width:m.width,height:m.height,fps:1/m.frameDuration.seconds);c.grade.exposure=Double(i)*0.1;clips.append(c)}
  let jobFolder=folder.appendingPathComponent("交接"),j=try ExportJournal(folder:jobFolder,clips:clips,format:"HEVC",roundTrip:false,template:nil)
  let store=LabStore(storageDirectory:folder.appendingPathComponent("state"));store.clips=clips
  let offline=folder.appendingPathComponent("offline.mp4");try fm.moveItem(at:clips[1].url,to:offline)
  await store.executeExchange(j,reveal:false)
  try require(j.job.entries.filter{$0.state=="verified"}.count==2 && !j.job.completed,"one offline source does not discard the other two completed outputs")
  try require(!fm.fileExists(atPath:jobFolder.appendingPathComponent("素材交接_FinalCut.fcpxml").path),"no incomplete XML published")
  let oldOutputs=j.job.entries.filter{$0.state=="verified"}.map{($0.output!,$0.outputStamp!)}
  try fm.moveItem(at:offline,to:clips[1].url)
  let resumed=try ExportJournal(folder:jobFolder),second=LabStore(storageDirectory:folder.appendingPathComponent("restarted-state"));second.clips=clips;second.grade.exposure=2.75
  await second.executeExchange(resumed,reveal:false)
  try require(resumed.job.completed && second.lastOutputs.count==3,"reload journal and finish all three outputs / both XML formats")
  for (name,stamp) in oldOutputs{try require(try FileStamp.read(resumed.mediaFolder.appendingPathComponent(name))==stamp,"completed output reused without re-encoding: \(name)")}
  try require(second.grade.exposure==2.75 && resumed.job.entries[0].clip.grade.exposure==0.1,"resume preserves frozen task grade and current UI grade")
  let allStamps=resumed.job.entries.map{$0.outputStamp!}
  // Simulate XML write failure after all media have already been verified.
  let xml=jobFolder.appendingPathComponent("素材交接_FinalCut.fcpxml");try fm.removeItem(at:xml);try fm.createDirectory(at:xml,withIntermediateDirectories:true)
  resumed.job.completed=false;try resumed.save();await second.executeExchange(resumed,reveal:false)
  try require(!resumed.job.completed && second.errorMessage != nil,"XML failure keeps the completed media and resumable journal")
  try fm.removeItem(at:xml);await second.executeExchange(resumed,reveal:false)
  try require(resumed.job.completed && resumed.job.entries.map{$0.outputStamp!}==allStamps,"retry XML generation without rendering any media again")
  let timing=try MediaTiming.read(clips[0].url);var missing=timing;missing.points.removeLast()
  do{_ = try MediaIntegrity.compare(timing,missing,name:"truncated");throw LabError(message:"accepted truncated output")}catch{try require(!error.localizedDescription.contains("accepted truncated"),"real frame loss still rejected")}
  var drift=timing;drift.points[10]=CMTimeAdd(drift.points[10],CMTime(value:1,timescale:24))
  do{_ = try MediaIntegrity.compare(timing,drift,name:"drift");throw LabError(message:"accepted shifted frame")}catch{try require(!error.localizedDescription.contains("accepted shifted"),"single shifted frame still rejected")}
  let cancelJob=try ExportJournal(folder:folder.appendingPathComponent("cancelled-job"),clips:clips,format:"HEVC",roundTrip:false,template:nil)
  let canceller=Task{try? await Task.sleep(nanoseconds:500_000_000);second.cancelExport()}
  await second.executeExchange(cancelJob,reveal:false);canceller.cancel()
  try require(!cancelJob.job.completed,"cancelled job does not publish XML")
  await second.executeExchange(try ExportJournal(folder:cancelJob.folder),reveal:false)
  try require(try ExportJournal(folder:cancelJob.folder).job.completed,"cancelled job resumes successfully")
  let changed=clips[0].url,handle=try FileHandle(forWritingTo:changed);try handle.seekToEnd();try handle.write(contentsOf:Data([0]));try handle.close()
  do{try resumed.checkSource(clips[0]);throw LabError(message:"accepted changed source")}catch{try require(!error.localizedDescription.contains("accepted changed"),"changed source blocked instead of mixing grades from another source")}
  var repeated=try await ExchangeMedia.read(input);repeated.duration=CMTime(value:9017,timescale:1000)
  let many=Array(repeating:repeated,count:1000),xmlLong=folder.appendingPathComponent("thousand-clips.xml")
  try ExchangeXML.xmeml(many,to:xmlLong)
  let doc=try XMLDocument(contentsOf:xmlLong),duration=try doc.nodes(forXPath:"/xmeml/sequence/duration").first!.stringValue!
  try require(abs(Double(duration)!*repeated.frameDuration.seconds-9017)<=repeated.frameDuration.seconds,"1000 mixed-duration clips do not accumulate per-clip rounding drift")
  let cache=try ExportJournal(folder:folder.appendingPathComponent("invalid-cache"),clips:[clips[1]],format:"HEVC",roundTrip:false,template:nil)
  let cacheDir=cache.mediaFolder.appendingPathComponent("NeedsReview");try fm.createDirectory(at:cacheDir,withIntermediateDirectories:true);try Data("incomplete video".utf8).write(to:cacheDir.appendingPathComponent("invalid.mp4"));try cache.failed(clips[1],error:"simulated crash",recovery:"invalid.mp4")
  await second.executeExchange(cache,reveal:false)
  try require(cache.job.completed && cache.job.entries[0].state=="verified","invalid recovery cache re-encoded instead of repeatedly failing")
  do{try ExportDisk.requireSpace(folder,minimum:Int64.max);throw LabError(message:"ignored full disk")}catch{try require(!error.localizedDescription.contains("ignored full disk"),"low disk space guard stops before encoding")}
  print("QUEUE PASS");fflush(stdout)
 }
 @MainActor static func recover(input:URL,folder:URL,project:URL)async throws {
  let p=try JSONDecoder().decode(Project.self,from:Data(contentsOf:project)),fm=FileManager.default
  let files=try fm.contentsOfDirectory(at:input.appendingPathComponent("Media"),includingPropertiesForKeys:nil).filter{["mov","mp4"].contains($0.pathExtension)}.sorted{$0.path<$1.path}
  var pairs=[(Clip,URL)]()
  for file in files{let matches=p.clips.filter{$0.url.deletingPathExtension().lastPathComponent+"_FilmLab"==file.deletingPathExtension().lastPathComponent};guard matches.count==1 else{throw LabError(message:"Cannot map \(file.lastPathComponent)")};pairs.append((matches[0],file))}
  let j=try ExportJournal(folder:folder,clips:pairs.map{$0.0},format:"ProRes 422",roundTrip:false,template:nil)
  for (clip,file) in pairs{let dest=j.mediaFolder.appendingPathComponent(file.lastPathComponent);try fm.copyItem(at:file,to:dest);let report=try await MediaIntegrity.finish(source:clip.url,rendered:dest,remux:j.mediaFolder.appendingPathComponent("repair-stage.mov"),timecode:nil,cancellation:MuxCancellation());try j.verified(clip,output:dest,report:report);print("RECOVERED \(file.lastPathComponent) \(report.sourceFrames) frames, repaired \(report.terminalHoldRepaired)")}
  let store=LabStore(storageDirectory:folder.appendingPathComponent("verification-state"));await store.executeExchange(j,reveal:false)
  try require(j.job.completed,"recovered original outputs and generated both handoff XMLs without re-encoding")
  try fm.removeItem(at:j.file) // Historical grade settings are unknown; recovery is not a re-render job.
  try "本包由失败交接中已完成的 3 条视频恢复，仅修正容器时间信息并重建 XML；画面和音频不重新压缩。保留原文件已经烘焙的效果；需要调整调色时请在软件内创建新交接任务。".write(to:folder.appendingPathComponent("恢复说明.txt"),atomically:true,encoding:.utf8)
 }

}
