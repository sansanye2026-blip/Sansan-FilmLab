import Foundation

struct FileStamp:Codable,Equatable {
 var bytes:UInt64;var modified:Double
 static func read(_ url:URL)throws->FileStamp{let a=try FileManager.default.attributesOfItem(atPath:url.path);return FileStamp(bytes:(a[.size] as? NSNumber)?.uint64Value ?? 0,modified:(a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)}
}
struct ExportEntry:Codable {
 var clip:Clip;var source:FileStamp?;var state="pending";var output:String?;var recovery:String?;var outputStamp:FileStamp?;var error:String?;var report:IntegrityReport?
}
struct ExportJob:Codable {
 var version=1;var created=Date();var format:String;var roundTrip:Bool;var template:ExchangeTemplate?;var entries:[ExportEntry];var completed=false;var projectID:UUID? = nil
}
final class ExportJournal {
 let folder:URL;var job:ExportJob
 var file:URL{folder.appendingPathComponent("FilmLab任务.json")}
 var mediaFolder:URL{folder.appendingPathComponent("Media",isDirectory:true)}
 init(folder:URL,clips:[Clip],format:String,roundTrip:Bool,template:ExchangeTemplate?,projectID:UUID?=nil)throws {
  self.folder=folder
  guard !clips.isEmpty,Set(clips.map{ExchangeXML.canonical($0.path)}).count==clips.count else{throw LabError(message:"交接列表有重复源文件，请先去除重复素材")}
  job=ExportJob(format:format,roundTrip:roundTrip,template:template,entries:clips.map{ExportEntry(clip:$0,source:try? FileStamp.read($0.url))},projectID:projectID)
  try FileManager.default.createDirectory(at:mediaFolder,withIntermediateDirectories:true);try save()
 }
 init(folder:URL)throws {
  self.folder=folder;job=try JSONDecoder().decode(ExportJob.self,from:Data(contentsOf:folder.appendingPathComponent("FilmLab任务.json")))
  guard job.version==1,!job.entries.isEmpty,job.entries.count<=10000,Set(job.entries.map{$0.clip.id}).count==job.entries.count else{throw LabError(message:"不支持或损坏的交接任务记录")}
  for entry in job.entries{for name in [entry.output,entry.recovery].compactMap({$0}){guard name==URL(fileURLWithPath:name).lastPathComponent,!name.hasPrefix("."),["mov","mp4"].contains(URL(fileURLWithPath:name).pathExtension.lowercased()) else{throw LabError(message:"交接任务的输出文件名无效")}}}
 }
 func save()throws{let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys];try encoder.encode(job).write(to:file,options:.atomic)}
 func index(_ clip:Clip)throws->Int{guard let i=job.entries.firstIndex(where:{$0.clip.id==clip.id}) else{throw LabError(message:"交接任务缺少素材记录")};return i}
 func checkSource(_ clip:Clip)throws {
  let e=job.entries[try index(clip)]
  guard let before=e.source,try before==FileStamp.read(clip.url) else{throw LabError(message:"源文件已改变或离线，不能沿用此任务：\(clip.name)。请找回原文件，或另建交接任务。")}
 }
 func reusable(_ clip:Clip)throws->URL? {
  try checkSource(clip);let e=job.entries[try index(clip)]
  guard e.state=="verified",let name=e.output,let stamp=e.outputStamp else{return nil}
  let url=mediaFolder.appendingPathComponent(name)
  return (try? FileStamp.read(url))==stamp ? url:nil
 }
 func begin(_ clip:Clip,output:URL)throws{let i=try index(clip);job.completed=false;job.entries[i].state="rendering";job.entries[i].output=output.lastPathComponent;job.entries[i].outputStamp=nil;job.entries[i].error=nil;try save()}
 func verified(_ clip:Clip,output:URL,report:IntegrityReport)throws{let i=try index(clip);job.entries[i].state="verified";job.entries[i].output=output.lastPathComponent;job.entries[i].outputStamp=try FileStamp.read(output);var recorded=report;recorded.terminalHoldRepaired=report.terminalHoldRepaired || (job.entries[i].report?.terminalHoldRepaired ?? false);job.entries[i].report=recorded;job.entries[i].error=nil;job.entries[i].recovery=nil;try save()}
 func failed(_ clip:Clip,error:String,recovery:String?=nil)throws{let i=try index(clip);job.entries[i].state="failed";job.entries[i].error=error;job.entries[i].recovery=recovery;try save()}
}

enum ExportDisk {
 static func requireSpace(_ folder:URL,minimum:Int64)throws {
  let values=try FileManager.default.attributesOfFileSystem(forPath:folder.path)
  if let free=values[.systemFreeSize] as? NSNumber,free.int64Value<minimum{throw LabError(message:"导出磁盘可用空间不足，已停止当前素材。请释放空间后继续任务；已完成素材保留。")}
 }
}
