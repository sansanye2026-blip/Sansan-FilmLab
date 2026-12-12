import Foundation
import AVFoundation

enum StudioVerification {
 static func check(_ value:Bool,_ name:String)throws{
  guard value else{throw LabError(message:name)}
  print("PASS \(name)");fflush(stdout)
 }
 @MainActor static func run()async {
  do{
   let dir=FileManager.default.temporaryDirectory.appendingPathComponent("FilmLabTest-"+UUID().uuidString)
   defer{try? FileManager.default.removeItem(at:dir)}
   try verifyGrade(dir)
   try OpticsVerification.run()
   for kind in ["fcpxml","xmeml"]{
    let doc=try ExchangeXML.document("<!DOCTYPE \(kind)><\(kind)><name>A&amp;B</name></\(kind)>")
    let parsed=try XMLDocument(data:doc.xmlData(options:.nodePrettyPrint),options:.nodeLoadExternalEntitiesNever)
    try check(parsed.rootElement()?.name==kind && parsed.rootElement()?.stringValue?.trimmingCharacters(in:.whitespacesAndNewlines)=="A&B","compact \(kind) with DOCTYPE survives write")
   }
   let stocks=FilmRenderer.shared.stocks
   try check(stocks.filter{!$0.isPrint}.count==121 && stocks.filter{$0.isPrint}.count==9,"complete material index")
   let stockIDs=Set(stocks.filter{$0.isPrint}.map(\.id))
   let failures=stocks.filter{!$0.positive && !$0.isPrint && !stockIDs.contains($0.printStock)}
   try check(failures.isEmpty,"recommended paper keys resolve \(failures.map(\.id))")
   try? FileManager.default.removeItem(at:dir)
   print("STUDIO PASS");exit(0)
  }catch{print("STUDIO FAIL \(error)");exit(1)}
 }
 @MainActor static func verifyGrade(_ dir:URL)throws{
  let s=LabStore(storageDirectory:dir)
  var src=Grade();src.film="kodak_gold_200";src.temperature=5230;src.outputSpace="pq";src.frameStyle="film35";src.advanced.optics.leak = .band
  src.inputProfile="rec709";src.advanced.dateOn=true;src.sharpness=1;src.maskEnabled=true
  var dest=Grade();dest.temperature=7125;dest.inputProfile="hlg";dest.aspect="9:16";dest.codeRange="legal";dest.crop.enabled=true;dest.crop.height=0.65
  try check(src.applying([],to:dest)==dest,"empty sync preserves all settings")
  var full=src;full.inputProfile=dest.inputProfile;full.codeRange=dest.codeRange
  try check(src.applying(Set(GradeGroup.allCases),to:dest)==full,"full sync preserves only source interpretation")
  let a=Clip(path:"/tmp/a.mp4",duration:1,width:320,height:180,fps:24,grade:src)
  let b=Clip(path:"/tmp/b.mp4",duration:1,width:320,height:180,fps:24,grade:dest)
  let c=Clip(path:"/tmp/missing.mp4",duration:0,width:0,height:0,fps:24,grade:dest,status:"素材离线")
  try check(s.previewEdge==960,"adaptive paused preview")
  s.isPlaying=true;try check(s.previewEdge==480,"adaptive playback preview")
  s.previewEdge=720;s.isPlaying=false;try check(s.previewEdge==720,"manual preview takes precedence")
  s.clips=[a,b,c];s.active=a.id;s.grade=src;s.selected=[a.id,b.id,c.id]
  s.syncGroups(GradeGroup.defaults)
  let result=s.clips[1].grade
  try check(result.advanced.optics==src.advanced.optics && result.maskEnabled && result.sharpness==1 && result.crop==dest.crop && result.aspect==dest.aspect && result.outputSpace==dest.outputSpace && result.inputProfile==dest.inputProfile && s.clips[2].grade==dest && s.lastSync.count==1,"grouped sync, framing, HDR, offline skip")
  s.revertSync()
  try check(s.clips[1].grade==dest && s.lastSync.isEmpty,"undo scoped sync")
  s.rate(b,4);s.saveVersion("look A");try s.flushProject()
  let copy=try JSONDecoder().decode(Project.self,from:Data(contentsOf:s.projectURL(s.currentProjectID)))
  try check(copy.clips[0].versions?.first?.grade==src && copy.clips[1].rating==4 && copy.clips[1].versions==nil,"snapshot & rating persistence and isolation")
  s.selected=[];try check(s.exportTargets.map(\.id)==[a.id],"single export fallback does not mutate selection")
 }
}

