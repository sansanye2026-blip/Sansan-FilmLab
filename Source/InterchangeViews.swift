import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension LabStore {
 func importEditingXML(){
  guard !projectBusy else{return}
  let panel=NSOpenPanel();panel.allowedContentTypes=[.xml,UTType(filenameExtension:"fcpxml") ?? .xml,UTType(filenameExtension:"fcpxmld") ?? .package];panel.prompt="新建独立剪辑工程"
  guard panel.runModal() == .OK,let url=panel.url else{return}
  Task{do{try await createEditingProject(url)}catch{errorMessage=error.localizedDescription}}
 }
 func showExchangeDialog(roundTrip:Bool){guard !projectBusy else{return};exchangeRoundTrip=roundTrip;showExchange=true}
 func beginExchange(){
  guard !projectBusy else{return}
  let template=interchange,roundTrip=exchangeRoundTrip
  var targets=clips.filter{selected.contains($0.id)}
  if roundTrip,let template{targets=template.videos.compactMap{path in clips.first{ExchangeXML.canonical($0.path)==path}};guard targets.count==template.videos.count else{errorMessage="原XML引用的视频尚未全部成功导入，请先找回离线素材";return}}
  else if targets.isEmpty,let clip=activeClip{targets=[clip]}
  guard !targets.isEmpty else{errorMessage="没有待处理素材";return}
  let panel=NSOpenPanel();panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.canCreateDirectories=true;panel.prompt="创建交接包"
  guard panel.runModal() == .OK,let parent=panel.url else{return}
  let name="FilmLab_交接_"+Date().formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute().second()).replacingOccurrences(of:"/",with:"-").replacingOccurrences(of:":",with:"-")+"_"+UUID().uuidString.prefix(6)
  let folder=parent.appendingPathComponent(name,isDirectory:true),format=exportFormat
  showExchange=false
  Task {do{
   let journal=try ExportJournal(folder:folder,clips:targets,format:format,roundTrip:roundTrip,template:template,projectID:currentProjectID)
   try rememberExchange(folder);await executeExchange(journal)
  }catch{errorMessage=error.localizedDescription}}
 }
 func rememberExchange(_ folder:URL)throws {
  resumeFolder=folder;try flushProject()
 }
 func resumeExchange(choose:Bool=false){
  guard !projectBusy else{return};var folder=resumeFolder
  if choose || folder==nil{let p=NSOpenPanel();p.canChooseFiles=false;p.canChooseDirectories=true;p.prompt="选择含 FilmLab任务.json 的交接文件夹";guard p.runModal() == .OK else{return};folder=p.url}
  guard let folder else{return}
  do{let journal=try ExportJournal(folder:folder)
   try validateJournalProject(journal)
   try rememberExchange(folder);Task{await executeExchange(journal)}}catch{errorMessage=error.localizedDescription}
 }
 func validateJournalProject(_ journal:ExportJournal)throws {
   if let id=journal.job.projectID,id != currentProjectID{throw LabError(message:"该任务属于另一个工程。请先在剪辑工程中切换到对应工程，再恢复任务。")}
   let paths=Set(clips.map{ExchangeXML.canonical($0.path)})
   guard journal.job.entries.allSatisfy({paths.contains(ExchangeXML.canonical($0.clip.path))}) else{throw LabError(message:"任务素材不属于当前工程，请先切换对应工程。")}
 }
 func executeExchange(_ journal:ExportJournal,reveal:Bool=true) async {
  guard !isExporting else{return}
  let folder=journal.folder,mediaFolder=journal.mediaFolder,targets=journal.job.entries.map{$0.clip},format=journal.job.format,roundTrip=journal.job.roundTrip,template=journal.job.template
  defer{isExporting=false}
  do {
    let timecodes=try roundTrip ? template.map{try ExchangeXML.timecodes($0)} ?? [:]:[:]
    await runExport(targets:targets,folder:mediaFolder,format:format,revealFolder:false,keepBusy:true,preserveTimecode:roundTrip,timecodes:timecodes,journal:journal)
    let outputs=lastOutputs;exportLabel="正在写入交接 XML";exportProgress=1
    guard !cancelled else{message="交接已取消，未生成XML；已完成视频保留";return}
    guard outputs.count==targets.count else{message="部分素材导出失败，未生成完整交接XML";if reveal{NSWorkspace.shared.open(folder)};return}
    var media=[ExchangeMedia](),descriptors=[String:ExchangeMedia]()
    for clip in targets{
     let key=ExchangeXML.canonical(clip.path)
     guard let output=outputs[key] else{throw LabError(message:"输出映射不完整")}
     let m=try await ExchangeMedia.read(output,color:clip.grade.outputSpace)
     let source=try await ExchangeMedia.read(clip.url)
     guard abs(m.seconds-source.seconds)<=max(m.frameDuration.seconds,source.frameDuration.seconds)+0.001 else{throw LabError(message:String(format:"%@：视频时长不一致（原片%.6f秒，输出%.6f秒）。已完成文件已保留，可继续交接任务。",clip.name,source.seconds,m.seconds))}
     media.append(m);descriptors[key]=m
    }
    try ExchangeXML.fcpxml(media,to:folder.appendingPathComponent("素材交接_FinalCut.fcpxml"))
    try ExchangeXML.xmeml(media,to:folder.appendingPathComponent("素材交接_Premiere_Resolve.xml"))
    try ExchangeXML.fcpxml(media,to:folder.appendingPathComponent("剪映_素材排列.fcpxml"))
    try ExchangeXML.xmeml(media,to:folder.appendingPathComponent("剪映_素材排列.xml"))
    if roundTrip,let template{try ExchangeXML.roundTrip(template,mapping:outputs,media:descriptors,to:folder.appendingPathComponent("原剪辑_调色返回."+(template.kind=="fcpxml" ? "fcpxml":"xml")))}
    let manifest=outputs.mapValues{$0.path}
    try JSONSerialization.data(withJSONObject:manifest,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("素材映射.json"),options:.atomic)
    let notes="""
    FilmLab 调色交接包
    1. Media 保存已调色的视频。XML引用这些输出文件；请保留文件夹，移动后在剪辑软件中重新链接Media。
    2. Final Cut：导入 素材交接_FinalCut.fcpxml，得到素材事件和素材排列序列。
    3. Premiere / Resolve：导入 素材交接_Premiere_Resolve.xml，得到按素材顺序排列的交接序列。Premiere不能直接读取FCPXML。
    4. \(roundTrip ? "原剪辑_调色返回 保留输入XML的剪辑结构，仅替换调色视频引用。请作为新项目/新序列导入检查。":"本包为素材交接，未包含输入剪辑结构。")
    5. 原XML中的字幕、转场、变速、轨道和色彩效果不被FilmLab删除；目标剪辑软件是否支持它们取决于原XML格式与宿主。原有调色效果可能与FilmLab输出叠加。
    6. 未处理的音频、照片、生成器等仍引用原素材位置。这里不是完整工程归档或跨格式时间线转换器。
    7. 本次输出 \(media.count) 条视频。剪映主页 → 本地草稿右侧“…” → 导入PR或FCP工程 → 选择 剪映_素材排列.fcpxml。只显示 .xml 时选择 剪映_素材排列.xml（FCP 7 格式）。两种都按素材顺序排列，保留 Media 文件夹。
    8. 剪映需保留原剪辑顺序时，选择 原剪辑_调色返回.fcpxml（仅FCPXML来源且包含工程序列）。字幕、转场、变速等需在目标软件逐项检查；不保证所有效果互通。
    """
    try notes.write(to:folder.appendingPathComponent("导入说明.txt"),atomically:true,encoding:.utf8)
    journal.job.completed=true;try journal.save()
    message="交接包已完成 · \(media.count)条视频 + XML";if reveal{NSWorkspace.shared.open(folder)}
   }catch{errorMessage="\(error.localizedDescription)\n任务已保存在：\(folder.path)\n可用“继续当前工程任务”恢复，已验证完成的素材不会重算。"}
 }
}
extension FilmLabView {
 var exchangeMenu:some View {
  Button{store.refreshProjects();store.showProjectHub=true}label:{Label("剪辑工程",systemImage:"rectangle.stack.fill")}.buttonStyle(LabButton(primary:true)).disabled(store.projectBusy)
 }
 var exchangeSheet:some View {
  let targets=store.exchangeRoundTrip ? store.clips:store.exportTargets
  let missing=targets.filter{$0.offline}
  let wrongCodec=store.exportFormat=="H.264" && targets.contains{$0.grade.outputSpace != "sdr"}
  return VStack(alignment:.leading,spacing:18){
   Text(store.exchangeRoundTrip ? "返回剪辑软件":"导出素材与 XML").font(.system(size:22,weight:.medium))
   if store.exchangeRoundTrip,let t=store.interchange{Text("\(store.projectName) · \(t.videos.count) 条原始视频").foregroundStyle(amber)}else{Text("\(store.projectName) · 只处理当前工程中已勾选素材；未勾选时处理当前素材。").foregroundStyle(muted)}
   Picker("输出格式",selection:$store.exportFormat){Text("ProRes 422 · MOV").tag("ProRes 422");Text("HEVC").tag("HEVC");Text("H.264 · SDR").tag("H.264")}
   Text("逐条调色并校验帧数、展示时间戳和音轨；任务记录随时保存。中断后可继续未完成素材，已完成素材不重算。恢复使用任务原参数，不改当前调色。").font(.system(size:12)).foregroundStyle(muted)
   Text("剪映请选择「剪映_素材排列.fcpxml」，如只能选 .xml 请用「剪映_素材排列.xml」。原剪辑返回沿用输入格式，素材排列单独生成。").font(.system(size:11)).foregroundStyle(muted)
   if !missing.isEmpty{Text("有 \(missing.count) 条素材离线，请先重新链接。").foregroundStyle(amber)}
   if wrongCodec{Text("包含 HDR 视频，请改选 HEVC 或 ProRes。").foregroundStyle(amber)}
   HStack{Button("取消"){store.showExchange=false};Spacer();Button("选择位置并开始"){store.beginExchange()}.buttonStyle(LabButton(primary:true)).disabled(!missing.isEmpty || wrongCodec || targets.isEmpty)}
  }.padding(26).frame(width:510).background(panelColor).preferredColorScheme(.dark)
 }
}
