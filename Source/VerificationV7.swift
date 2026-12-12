import Foundation
import AVFoundation
import Darwin

struct VerificationV7 {
 static func check(_ value:Bool,_ name:String)throws{guard value else{throw LabError(message:name)};print("PASS "+name);fflush(stdout)}
 @MainActor static func run()async {
  do{
   let args=CommandLine.arguments,i=args.firstIndex(of:"--verify-v7")!,original=URL(fileURLWithPath:args[i+1]),folder=URL(fileURLWithPath:args[i+2]),fm=FileManager.default
   try fm.createDirectory(at:folder,withIntermediateDirectories:true)
   let state=folder.appendingPathComponent("state");try fm.createDirectory(at:state,withIntermediateDirectories:true);let originalData=try Data(contentsOf:original);try originalData.write(to:state.appendingPathComponent("Autosave.filmlab"))
   let old=try JSONDecoder().decode(Project.self,from:originalData),s=LabStore(storageDirectory:state);s.loadWorkspace(loadPreview:false)
   try check(s.projects.count==2 && s.clips.count==3 && s.interchange != nil,"mixed legacy library migrated to independent 14 / 3 projects")
   try check(s.projectName=="未命名项目","FCPXML bundle project name replaces Info")
   let all=try s.projects.map{try JSONDecoder().decode(Project.self,from:Data(contentsOf:s.projectURL($0.id)))}
   let preserved=all.flatMap{$0.clips};try check(preserved.count==old.clips.count && Set(preserved.map{$0.id})==Set(old.clips.map{$0.id}),"all 17 original clip identities preserved exactly once")
   try check(old.clips.allSatisfy{c in preserved.first{$0.id==c.id}?.grade==c.grade},"all existing grade values preserved")
   let backups=try fm.contentsOfDirectory(at:state.appendingPathComponent("Backups"),includingPropertiesForKeys:nil);try check(try Data(contentsOf:backups[0])==originalData,"exact pre-migration backup retained")
   let xmlID=s.currentProjectID,library=s.projects.first{!$0.editing}!.id
   s.clips[0].grade.exposure=0.456;s.grade=s.clips[0].grade;s.selected=[s.clips[0].id];s.undoStack=[Grade()];s.lastSync=[s.clips[0].id:Grade()];s.persist()
   try s.switchProject(library,loadPreview:false);try check(s.clips.count==14 && s.selected.isEmpty && s.undoStack.isEmpty && s.lastSync.isEmpty && s.interchange==nil,"switch clears selection, history, sync and XML state")
   try await Task.sleep(nanoseconds:650_000_000)
   let session=try JSONDecoder().decode(WorkspaceSession.self,from:Data(contentsOf:state.appendingPathComponent("Workspace.json")))
   try check(session.active==library,"delayed autosave cannot overwrite the new active project")
   try s.switchProject(xmlID,loadPreview:false);try check(s.clips[0].grade.exposure==0.456,"switching back restores that project's own grade")
   let demo=Bundle.main.url(forResource:"Demo",withExtension:"mp4")!,m=try await ExchangeMedia.read(demo),bundle=folder.appendingPathComponent("独立剪辑.fcpxmld");try fm.createDirectory(at:bundle,withIntermediateDirectories:true);try ExchangeXML.fcpxml([m],to:bundle.appendingPathComponent("Info.fcpxml"))
   try await s.createEditingProject(bundle,loadPreview:false);let a=s.currentProjectID
   try check(s.clips.count==1 && s.projectName=="独立剪辑" && s.resumeFolder==nil,"XML import creates a separate named project with no old task")
   s.clips[0].grade.exposure=1.25;s.grade=s.clips[0].grade;try s.flushProject()
   let journal=try ExportJournal(folder:folder.appendingPathComponent("task-a"),clips:s.clips,format:"HEVC",roundTrip:false,template:s.interchange,projectID:a)
   try await s.createEditingProject(bundle,loadPreview:false);let b=s.currentProjectID
   try check(a != b && s.clips.count==1 && s.clips[0].grade.exposure==Grade().exposure,"same media in another XML project has independent grading")
   do{try s.validateJournalProject(journal);throw LabError(message:"cross-project task accepted")}catch{try check(!error.localizedDescription.contains("cross-project task accepted"),"task from another project blocked even when media paths match")}
   try s.switchProject(a,loadPreview:false);try check(s.clips[0].grade.exposure==1.25,"original XML project retains edits after second XML import")
   let bad=folder.appendingPathComponent("bad.xml");try Data("not XML".utf8).write(to:bad)
   do{try await s.createEditingProject(bad,loadPreview:false);throw LabError(message:"bad XML accepted")}catch{try check(s.currentProjectID==a && s.clips.count==1,"invalid XML leaves current project unchanged")}
   try s.flushProject();let restarted=LabStore(storageDirectory:state);restarted.loadWorkspace(loadPreview:false)
   try check(restarted.currentProjectID==a && restarted.clips.count==1 && restarted.clips[0].grade.exposure==1.25,"restart restores only the active project and its grade")
   try s.newMaterialProject(loadPreview:false);try check(s.clips.isEmpty && s.interchange==nil && s.resumeFolder==nil,"new material project starts empty and independent")
   try s.openProjectFile(original,loadPreview:false);try check(s.clips.count==3 && s.interchange != nil,"opening an old mixed project file also separates unrelated media")
   let broken=folder.appendingPathComponent("broken-state");try fm.createDirectory(at:broken,withIntermediateDirectories:true);try Data("invalid".utf8).write(to:broken.appendingPathComponent("Workspace.json"));let blocked=LabStore(storageDirectory:broken);blocked.loadWorkspace(loadPreview:false);blocked.persist();try await Task.sleep(nanoseconds:600_000_000)
   try check(blocked.persistenceBlocked && !fm.fileExists(atPath:broken.appendingPathComponent("Autosave.filmlab").path),"corrupt workspace blocks writes instead of replacing saved work")
   try check(try Data(contentsOf:original)==originalData,"real input project never modified by verification")
   print("WORKSPACE PASS");exit(0)
  }catch{print("WORKSPACE FAIL: \(error.localizedDescription)");exit(1)}
 }
}
