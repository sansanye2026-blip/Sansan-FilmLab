import Foundation
import AVFoundation
import AppKit

struct ProjectSummary:Identifiable {var id:UUID;var name:String;var count:Int;var editing:Bool;var modified:Date}
struct WorkspaceSession:Codable {var version=1;var active:UUID}

extension LabStore {
 func afterProjectHub(_ action:@escaping()->Void){projectHubAction=action;showProjectHub=false}
 func completeProjectHubAction(){let action=projectHubAction;projectHubAction=nil;action?()}
 var projectsDirectory:URL{defaultDirectory.appendingPathComponent("Projects",isDirectory:true)}
 var projectBusy:Bool{isImporting || isExporting}
 func projectURL(_ id:UUID)->URL{projectsDirectory.appendingPathComponent(id.uuidString+".filmlab")}
 func projectSnapshot()->Project{Project(clips:clips,active:active,interchange:interchange,id:currentProjectID,name:projectName,resumePath:resumeFolder?.path)}
 func writeProject(_ p:Project,makeActive:Bool)throws {
  guard !persistenceBlocked,let id=p.id else{throw LabError(message:"工程存储未就绪，请保留现有文件并重新打开软件")}
  try FileManager.default.createDirectory(at:projectsDirectory,withIntermediateDirectories:true)
  let data=try JSONEncoder().encode(p);try data.write(to:projectURL(id),options:.atomic)
  if makeActive{
   try JSONEncoder().encode(WorkspaceSession(active:id)).write(to:defaultDirectory.appendingPathComponent("Workspace.json"),options:.atomic)
   // Compatibility snapshot; the independent project files are authoritative.
   try data.write(to:defaultDirectory.appendingPathComponent("Autosave.filmlab"),options:.atomic)
  }
 }
 func flushProject()throws{saveTask?.cancel();try writeProject(projectSnapshot(),makeActive:true);refreshProjects()}
 func refreshProjects(){
  let urls=(try? FileManager.default.contentsOfDirectory(at:projectsDirectory,includingPropertiesForKeys:[.contentModificationDateKey])) ?? []
  projects=urls.filter{$0.pathExtension=="filmlab"}.compactMap{url in
   guard let data=try? Data(contentsOf:url),let p=try? JSONDecoder().decode(Project.self,from:data),let id=p.id else{return nil}
   return ProjectSummary(id:id,name:p.name ?? "未命名工程",count:p.clips.count,editing:p.interchange != nil,modified:(try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
  }.sorted{$0.modified>$1.modified}
 }
 func restoreProject(_ p:Project,loadPreview:Bool=true){
  saveTask?.cancel();saveTask=nil;cancelPreviewWork(resetLibrary:true)
  scopeWindow.panel?.orderOut(nil);scopeVisible=false
  player.pause();isPlaying=false;player.replaceCurrentItem(with:nil);playerObservation=nil
  active=nil;selected=[];undoStack=[];redoStack=[];lastSync=[:];lastOutputs=[:]
  thumbnails=[:];filmThumbs=[:];rawFrame=nil;rawFrameID=nil;buildingThumbs=false
  currentTime=0;bypass=false;compare=false;grade=Grade();scopeImage=nil;histogram=Array(repeating:Array(repeating:0,count:128),count:3)
  currentProjectID=p.id ?? UUID();projectName=p.name ?? "未命名工程";interchange=p.interchange;resumeFolder=p.resumePath.map{URL(fileURLWithPath:$0)}
  clips=p.clips;for i in clips.indices{clips[i].status=FileManager.default.fileExists(atPath:clips[i].path) ? "就绪":"素材离线"}
  if let id=p.active,clips.contains(where:{$0.id==id}){active=id}else{active=clips.first?.id}
  if let clip=activeClip{grade=clip.grade;if loadPreview && !clip.offline{rebuildPlayer(newAsset:true);prepareFilmThumbnails()}}
  if loadPreview{for clip in clips where !clip.offline{makeThumbnail(clip)}}
  message="\(projectName) · \(clips.count) 条素材 · 工程独立保存"
 }
 func loadWorkspace(loadPreview:Bool=true){
  do{
   let sessionURL=defaultDirectory.appendingPathComponent("Workspace.json")
   if FileManager.default.fileExists(atPath:sessionURL.path){
    let session=try JSONDecoder().decode(WorkspaceSession.self,from:Data(contentsOf:sessionURL));guard session.version==1 else{throw LabError(message:"工程库版本暂不支持")}
    let p=try JSONDecoder().decode(Project.self,from:Data(contentsOf:projectURL(session.active)))
    guard p.id==session.active else{throw LabError(message:"工程身份与索引不一致")};restoreProject(p,loadPreview:loadPreview)
   }else{
    let oldURL=defaultDirectory.appendingPathComponent("Autosave.filmlab")
    if FileManager.default.fileExists(atPath:oldURL.path){
     let data=try Data(contentsOf:oldURL),old=try JSONDecoder().decode(Project.self,from:data)
     let backup=defaultDirectory.appendingPathComponent("Backups",isDirectory:true);try FileManager.default.createDirectory(at:backup,withIntermediateDirectories:true)
     try data.write(to:backup.appendingPathComponent("分工程前-\(UUID().uuidString).filmlab"),options:.atomic)
     var current=old;current.id=UUID();current.name=old.name ?? "素材调色"
     let last=(try? Data(contentsOf:defaultDirectory.appendingPathComponent("LastExchange.json"))).flatMap{try? JSONDecoder().decode(String.self,from:$0)}
     func compatibleResume(_ clips:[Clip])->String?{guard let last,let journal=try? ExportJournal(folder:URL(fileURLWithPath:last)) else{return nil};let paths=Set(clips.map{ExchangeXML.canonical($0.path)});return journal.job.entries.allSatisfy{paths.contains(ExchangeXML.canonical($0.clip.path))} ? last:nil}
     if let template=old.interchange{
      let paths=Set(template.videos.map{ExchangeXML.canonical($0)})
      let unrelated=old.clips.filter{!paths.contains(ExchangeXML.canonical($0.path))}
      current.clips=old.clips.filter{paths.contains(ExchangeXML.canonical($0.path))}
      current.name=editingProjectName(template)
      if !current.clips.contains(where:{$0.id==current.active}){current.active=current.clips.first?.id}
      if !unrelated.isEmpty{let library=Project(clips:unrelated,active:unrelated.first?.id,id:UUID(),name:"原素材库",resumePath:compatibleResume(unrelated));try writeProject(library,makeActive:false)}
     }
     current.resumePath=compatibleResume(current.clips);try writeProject(current,makeActive:true);restoreProject(current,loadPreview:loadPreview)
    }else{let p=projectSnapshot();try writeProject(p,makeActive:true);restoreProject(p,loadPreview:loadPreview)}
   };refreshProjects()
  }catch{persistenceBlocked=true;errorMessage="无法读取工程库，已停止自动写入以保留原文件：\(error.localizedDescription)"}
 }
 func editingProjectName(_ template:ExchangeTemplate)->String{
  if template.name=="Info",template.directory.hasSuffix(".fcpxmld"){return URL(fileURLWithPath:template.directory).deletingPathExtension().lastPathComponent}
  return template.name
 }
 func switchProject(_ id:UUID,loadPreview:Bool=true)throws{
  guard !projectBusy,id != currentProjectID else{return}
  let p=try JSONDecoder().decode(Project.self,from:Data(contentsOf:projectURL(id)));guard p.id==id else{throw LabError(message:"工程记录无效")}
  try flushProject();try writeProject(p,makeActive:true);restoreProject(p,loadPreview:loadPreview);refreshProjects()
 }
 func selectProject(_ id:UUID){do{try switchProject(id);showProjectHub=false}catch{errorMessage=error.localizedDescription}}
 func newMaterialProject(loadPreview:Bool=true)throws{
  guard !projectBusy else{return};try flushProject()
  let p=Project(clips:[],active:nil,id:UUID(),name:"素材工程 \(projects.filter{!$0.editing}.count+1)")
  try writeProject(p,makeActive:true);restoreProject(p,loadPreview:loadPreview);refreshProjects()
 }
 func createMaterialProject(){do{try newMaterialProject();showProjectHub=false}catch{errorMessage=error.localizedDescription}}
 func renameCurrentProject(_ name:String){let clean=name.trimmingCharacters(in:.whitespacesAndNewlines);guard !clean.isEmpty,clean.count<=100,!projectBusy else{return};let old=projectName;projectName=clean;do{try flushProject()}catch{projectName=old;errorMessage=error.localizedDescription}}
 func openProjectFile(_ url:URL,loadPreview:Bool=true)throws{
  guard !projectBusy else{return};var p=try JSONDecoder().decode(Project.self,from:Data(contentsOf:url));try flushProject()
  p.id=UUID();p.name=p.name ?? url.deletingPathExtension().lastPathComponent;p.resumePath=nil
  if let template=p.interchange{let paths=Set(template.videos.map{ExchangeXML.canonical($0)});let unrelated=p.clips.filter{!paths.contains(ExchangeXML.canonical($0.path))}
   if !unrelated.isEmpty{try writeProject(Project(clips:unrelated,active:unrelated.first?.id,id:UUID(),name:(p.name ?? "导入工程")+" · 原素材"),makeActive:false)}
   p.clips=p.clips.filter{paths.contains(ExchangeXML.canonical($0.path))};if !p.clips.contains(where:{$0.id==p.active}){p.active=p.clips.first?.id}
  }
  try writeProject(p,makeActive:true);restoreProject(p,loadPreview:loadPreview);refreshProjects();showProjectHub=false
 }
 func createEditingProject(_ url:URL,loadPreview:Bool=true)async throws{
  guard !projectBusy else{return}
  let template=try ExchangeXML.load(url);try flushProject();isImporting=true;defer{isImporting=false}
  var imported=[Clip](),offline=[String]()
  for path in template.videos{
   let url=URL(fileURLWithPath:path)
   do{let m=try await ExchangeMedia.read(url);imported.append(Clip(path:path,duration:m.seconds,width:m.width,height:m.height,fps:1/m.frameDuration.seconds))}
   catch{var clip=Clip(path:path,duration:0,width:0,height:0,fps:24);clip.status="素材离线";imported.append(clip);offline.append(url.lastPathComponent)}
  }
  let p=Project(clips:imported,active:imported.first?.id,interchange:template,id:UUID(),name:editingProjectName(template))
  try writeProject(p,makeActive:true);restoreProject(p,loadPreview:loadPreview);refreshProjects();showProjectHub=false
  if !offline.isEmpty{message="\(projectName) · \(offline.count) 条素材离线，原XML已保留"}
 }
}
