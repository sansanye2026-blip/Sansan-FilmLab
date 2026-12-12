import SwiftUI
import AppKit
import AVKit
import UniformTypeIdentifiers

@MainActor final class PlaybackClock: ObservableObject {
 @Published var seconds=0.0
}

@MainActor final class LabStore:ObservableObject {
 @Published var currentProjectID=UUID(){
  didSet{if oldValue != currentProjectID{cancelPreviewWork(resetLibrary:true)}}
 }
 @Published var projectName="素材调色"
 @Published var projects:[ProjectSummary]=[]
 @Published var showProjectHub=false
 var persistenceBlocked=false
 var projectHubAction:(()->Void)?
 @Published var clips:[Clip]=[]
 @Published var selected:Set<UUID>=[]
 @Published var active:UUID?
 @Published var grade=Grade()
 @Published var thumbnails:[UUID:NSImage]=[:]
 let player=AVPlayer()
 let clock=PlaybackClock()
 var currentTime:Double {
  get{clock.seconds}
  set{clock.seconds=newValue}
 }
 @Published var isPlaying=false{
  didSet{if oldValue != isPlaying{previewActivityChanged();adaptPrecision()}}
 }
 @Published var bypass=false
 @Published var compare=false
 @Published var comparePosition=0.5
 @Published var zoom=1.0
 // Zero selects adaptive monitoring. Manual precision always takes precedence.
 @Published var precision=0.0
 var previewEdge:Double {
  get{precision>0 ? precision:(isPlaying ? 480:960)}
  set{precision=newValue}
 }
 var precisionTask:Task<Void,Never>?
 func changePrecision(_ value:Double){
  precisionTask?.cancel();precision=value
  if activeClip?.offline==false{rebuildPlayer()}
 }
 func adaptPrecision(){
  precisionTask?.cancel()
  guard precision==0,!isExporting,let item=player.currentItem,let clip=activeClip,!clip.offline else{return}
  let token=revision
  precisionTask=Task{[weak self,weak item] in
   guard let self else{return}
   if !self.isPlaying{do{try await Task.sleep(nanoseconds:180_000_000)}catch{return}}
   guard !Task.isCancelled,let item,self.player.currentItem === item,self.precision==0,self.revision==token,!self.isExporting else{return}
   let target=FrameLayout.size(source:CGSize(width:clip.width,height:clip.height),grade:self.grade,maxEdge:self.previewEdge)
   if item.videoComposition?.renderSize != target{
    if self.seeking {self.refreshWanted=true}else{self.replaceComposition(item,clip:clip)}
   }
  }
 }
 @Published var nativeHDR=false
 @Published var displayHDR=HDRDisplayInfo()
 @Published var filmThumbs:[String:NSImage]=[:]
 @Published var buildingThumbs=false
 let scopeWindow=ScopeWindow()
 @Published var analyzing=false
 @Published var latitudeReport="分析当前帧，测量所选胶片与相纸的可用范围。"
 @Published var scopeVisible=false{
  didSet{if !scopeVisible{scopeTask?.cancel();compositionTask?.cancel()}}
 }
 @Published var lastSync:[UUID:Grade]=[:]
 @Published var pairPaper=false
 var live=LiveGrade(Grade())
 @Published var paperThumbs:[String:NSImage]=[:]
 var previewQueue=PreviewQueue()
 var assetTask:Task<Void,Never>?
 var redrawTask:Task<Void,Never>?
 var scopeTask:Task<Void,Never>?
 var seekGoal:CMTime?
 var seeking=false
 var seekRevision=0
 var scopeRevision=0
 var libraryWorkers=0
 var libraryJobs:[(project:UUID,id:UUID,url:URL,time:Double)]=[]
 var refreshWanted=false
 var thumbnailTask:Task<Void,Never>?
 var rawFrame:RawFrame?
 var rawFrameID:UUID?
 var lastHistory=Date.distantPast
 @Published var message="导入视频，开始你的第一卷。"
 @Published var errorMessage:String?
 @Published var isImporting=false
 @Published var isExporting=false{
  didSet{if oldValue != isExporting{previewActivityChanged();if !isExporting{adaptPrecision()}}}
 }
 @Published var exportProgress=0.0
 @Published var exportLabel=""
 @Published var exportFormat="HEVC"
 @Published var showCrop=false
 @Published var cropImage:NSImage?
 @Published var resumeFolder:URL?
 @Published var interchange:ExchangeTemplate?
 @Published var showExchange=false
 @Published var exchangeRoundTrip=false
 var lastOutputs:[String:URL]=[:]
 @Published var showExport=false
 @Published var showAbout=false
 @Published var scopeImage:NSImage?
 @Published var histogram:[[Double]]=Array(repeating:Array(repeating:0,count:128),count:3)
 @Published var undoStack:[Grade]=[]
 @Published var redoStack:[Grade]=[]
 var compositionTask:Task<Void,Never>?
 var saveTask:Task<Void,Never>?
 var session:AVAssetExportSession?
 var playerObservation:NSKeyValueObservation?
 var cancelled=false
 let muxCancellation=MuxCancellation()
 var timer:Any?
 var endToken:Any?
 var revision=0
 let storageOverride:URL?
 var defaultDirectory:URL {
  if let storageOverride{return storageOverride}
  return FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("SansanFilmLab")
 }
 var activeClip:Clip? {clips.first {$0.id==active}}
 var renderer:FilmRenderer {FilmRenderer.shared}
 init(storageDirectory:URL?=nil) {
  storageOverride=storageDirectory
  timer=player.addPeriodicTimeObserver(forInterval:CMTime(seconds:0.1,preferredTimescale:600),queue:.main){[weak self] _ in
   Task { @MainActor in
    guard let self,self.player.currentItem != nil else{return}
    let time=self.player.currentTime().seconds
    if time.isFinite,!self.seeking,abs(self.currentTime-time)>0.0001{self.currentTime=time}
    let playing=self.player.rate>0
    if self.isPlaying != playing{self.isPlaying=playing}
   }
  }
  endToken=NotificationCenter.default.addObserver(forName:.AVPlayerItemDidPlayToEndTime,object:nil,queue:.main){[weak self] note in
   guard let finished=note.object as? AVPlayerItem else{return}
   Task { @MainActor in
    guard let self,self.player.currentItem === finished,self.player.rate==0 else{return}
    self.isPlaying=false
   }
  }
 }
 deinit{
  if let timer{player.removeTimeObserver(timer)}
  if let endToken{NotificationCenter.default.removeObserver(endToken)}
  thumbnailTask?.cancel();assetTask?.cancel();redrawTask?.cancel();scopeTask?.cancel();compositionTask?.cancel()
 }
 func start(){loadWorkspace()}
 func importPanel() {
  guard !projectBusy,interchange==nil else{return}
  let panel=NSOpenPanel();panel.allowsMultipleSelection=true;panel.canChooseDirectories=true
  panel.allowedContentTypes=[.movie,.mpeg4Movie,.quickTimeMovie];panel.prompt="导入视频"
  if panel.runModal() == .OK {importURLs(panel.urls)}
 }
 func importURLs(_ urls:[URL]) {
  guard !projectBusy else{return}
  guard interchange==nil else{errorMessage="剪辑工程的素材由XML确定。请先切换或新建素材工程，再添加独立视频。";return}
  isImporting=true
  Task {
   var input:[URL]=[]
   for url in urls {
    var dir:ObjCBool=false
    if FileManager.default.fileExists(atPath:url.path,isDirectory:&dir),dir.boolValue {
     let values=(try? FileManager.default.contentsOfDirectory(at:url,includingPropertiesForKeys:nil)) ?? []
     input += values.filter { ["mov","mp4","m4v"].contains($0.pathExtension.lowercased()) }
    } else {input.append(url)}
   }
   var failures:[String]=[]
   for url in input {
    if clips.contains(where:{$0.path==url.path}) {continue}
    do {
     let asset=AVURLAsset(url:url)
     guard let track=try await asset.loadTracks(withMediaType:.video).first else {throw LabError(message:"没有可读取的视频轨道")}
     let duration=try await asset.load(.duration).seconds
     let size=try await track.load(.naturalSize)
     let transform=try await track.load(.preferredTransform)
     let rect=CGRect(origin:.zero,size:size).applying(transform)
     let fps=try await track.load(.nominalFrameRate)
     guard duration.isFinite,duration>0 else {throw LabError(message:"视频时长无效")}
     let clip=Clip(path:url.path,duration:duration,width:Int(abs(rect.width)),height:Int(abs(rect.height)),fps:Double(fps))
     clips.append(clip);makeThumbnail(clip)
     if active==nil {activate(clip.id)}
    } catch {failures.append("\(url.lastPathComponent)：\(error.localizedDescription)")}
   }
   isImporting=false;message="素材库 · \(clips.count) 条视频";persist()
   if !failures.isEmpty {errorMessage=failures.joined(separator:"\n")}
  }
 }
 // Keep bulk imports from launching a decoder per clip. Project identity is
 // checked both before starting work and when delivering each image.
 func makeThumbnail(_ clip:Clip) {
  guard clip.duration>0 else{return}
  libraryJobs.append((currentProjectID,clip.id,clip.url,min(clip.duration*0.2,1)))
  drainThumbnailQueue()
 }
 func drainThumbnailQueue(){
  while !isExporting,libraryWorkers<2,!libraryJobs.isEmpty {
   let job=libraryJobs.removeFirst()
   guard job.project==currentProjectID else{continue}
   libraryWorkers+=1
   Task{[weak self] in
    let gen=AVAssetImageGenerator(asset:AVURLAsset(url:job.url))
    gen.appliesPreferredTrackTransform=true;gen.maximumSize=CGSize(width:320,height:200)
    let result=try? await gen.image(at:CMTime(seconds:job.time,preferredTimescale:600))
    guard let self else{return}
    self.libraryWorkers-=1
    if let result,job.project==self.currentProjectID,self.clips.contains(where:{$0.id==job.id && $0.path==job.url.path}){
     self.thumbnails[job.id]=NSImage(cgImage:result.image,size:.zero)
    }
    self.drainThumbnailQueue()
   }
  }
 }
 func activate(_ id:UUID) {
  guard !isExporting,let clip=clips.first(where:{$0.id==id}) else {return}
  player.pause();bypass=false;compare=false;comparePosition=0.5;lastHistory = .distantPast;active=id;grade=clip.grade;currentTime=0;undoStack=[];redoStack=[]
  
  if clip.offline{scopeWindow.panel?.orderOut(nil);scopeVisible=false;cancelPreviewWork();player.replaceCurrentItem(with:nil);isPlaying=false}else{rebuildPlayer(newAsset:true);prepareFilmThumbnails()};persist()
 }
 func toggleSelected(_ id:UUID) {if selected.contains(id){selected.remove(id)}else{selected.insert(id)}}
 func change(_ new:Grade) {
  guard new != grade,!projectBusy,activeClip?.offline != true else {return}
  if bypass{bypass=false}
  if Date().timeIntervalSince(lastHistory)>0.4 {undoStack.append(grade);if undoStack.count>100{undoStack.removeFirst()}};lastHistory=Date();redoStack=[]
  grade=new;commitGrade()
 }
 func commitGrade() {
  if let active,lastSync[active] != nil{lastSync.removeValue(forKey:active)}
  if let i=clips.firstIndex(where:{$0.id==active}) {clips[i].grade=grade;clips[i].status="已调色"}
  schedulePreview();invalidateStockPreviews();persist()
 }
 func binding(_ key:WritableKeyPath<Grade,Double>)->Binding<Double> {Binding(get:{self.grade[keyPath:key]},set:{var g=self.grade;g[keyPath:key]=$0;self.change(g)})}
 func boolBinding(_ key:WritableKeyPath<Grade,Bool>)->Binding<Bool> {Binding(get:{self.grade[keyPath:key]},set:{var g=self.grade;g[keyPath:key]=$0;self.change(g)})}
 func arrayBinding(_ key:WritableKeyPath<Grade,[Double]>,_ i:Int)->Binding<Double> {Binding(get:{self.grade[keyPath:key][i]},set:{var g=self.grade;g[keyPath:key][i]=$0;self.change(g)})}
 func undo(){guard !projectBusy else{return};guard let g=undoStack.popLast() else{return};redoStack.append(grade);grade=g;commitGrade()}
 func redo(){guard !projectBusy else{return};guard let g=redoStack.popLast() else{return};undoStack.append(grade);grade=g;commitGrade()}
 func reset(){var g=Grade();g.inputProfile=grade.inputProfile;g.codeRange=grade.codeRange;g.outputSpace=grade.outputSpace;change(g)}
 func pickFilm(_ id:String) {
  guard let film=renderer.stocks.first(where:{$0.id==id}),!isExporting else{return}
  var g=grade;g.film=id;g.filmEnabled=true;bypass=false
  let paper=renderer.stocks.first{$0.id==g.paper}
  if pairPaper || paper?.monochrome != film.monochrome {g.paper=film.printStock}
  lastHistory = .distantPast;if grade==g{schedulePreview()}else{change(g)}
  message="已应用 \(film.name) · 仅当前素材"
 }
 func syncSelected(){guard !projectBusy else{return};lastSync=[:];for i in clips.indices where selected.contains(clips[i].id) && clips[i].id != active {lastSync[clips[i].id]=clips[i].grade;let input=clips[i].grade.inputProfile;let range=clips[i].grade.codeRange;clips[i].grade=grade;clips[i].grade.inputProfile=input;clips[i].grade.codeRange=range;clips[i].status="已同步"};persist();message="已同步风格到 \(lastSync.count) 条视频，保留各自输入色彩空间；可撤回"}
 func undoSync(){
  guard !projectBusy else{return}
  let activeBefore=active.flatMap{lastSync[$0]}
  for i in clips.indices{if let previous=lastSync[clips[i].id]{clips[i].grade=previous;clips[i].status="已撤回同步"}}
  lastSync=[:]
  if let activeBefore{grade=activeBefore;schedulePreview();invalidateStockPreviews()}
  persist()
 }
 func removeSelected() {
  guard !projectBusy else{return}
  guard interchange==nil else{return}
  lastSync=lastSync.filter{!selected.contains($0.key)}
  libraryJobs.removeAll{selected.contains($0.id)}
  thumbnails=thumbnails.filter{!selected.contains($0.key)}
  clips.removeAll {selected.contains($0.id)}
  if !clips.contains(where:{$0.id==active}){scopeWindow.panel?.orderOut(nil);scopeVisible=false;undoStack=[];redoStack=[];cancelPreviewWork();player.pause();isPlaying=false;active=nil;player.replaceCurrentItem(with:nil);if let first=clips.first{activate(first.id)}}
  selected=[];persist()
 }
 func schedulePreview() {
  guard !isExporting else{return}
  live.update(grade,bypass:bypass,split:compare ? comparePosition:nil)
  previewQueue.foregroundUntil=ProcessInfo.processInfo.systemUptime+0.18
  scheduleScope()
  guard redrawTask==nil else{return}
  let token=revision
  redrawTask=Task{[weak self] in
   do{try await Task.sleep(nanoseconds:33_000_000)}catch{return}
   guard let self,!Task.isCancelled,self.revision==token else{return}
   self.redrawTask=nil
   guard !self.isExporting,let item=self.player.currentItem,let clip=self.activeClip else{return}
   let expected=FrameLayout.size(source:CGSize(width:clip.width,height:clip.height),grade:self.grade,maxEdge:self.previewEdge)
   let formatChanged=item.videoComposition?.renderSize != expected || item.videoComposition?.colorTransferFunction != ColorPipeline.tags(self.previewOutput).1
   if formatChanged || self.player.rate==0 {
    if self.seeking{self.refreshWanted=true;return}
    self.replaceComposition(item,clip:clip)
   }
  }
 }
 func replaceComposition(_ item:AVPlayerItem,clip:Clip){
  live.update(grade,bypass:bypass,split:compare ? comparePosition:nil)
  item.videoComposition=renderer.composition(asset:item.asset,grade:grade,seed:clipSeed(clip.id),preview:previewEdge,bypass:bypass,live:live,previewOutput:previewOutput)
  if player.rate==0{queueSeek(player.currentTime())}
 }
 func rebuildPlayer(newAsset:Bool=false) {
  guard !isExporting,let clip=activeClip,!clip.offline else{return}
  if !newAsset{
   if let item=player.currentItem{replaceComposition(item,clip:clip)}
   if assetTask != nil || player.currentItem != nil{return}
  }
  cancelPreviewWork()
  let token=revision
  player.pause();isPlaying=false;player.replaceCurrentItem(with:nil);playerObservation=nil
  live.update(grade,bypass:bypass,split:compare ? comparePosition:nil)
  // Asset and track metadata can live on a slow external volume. Do not
  // synchronously probe them when a card is selected.
  assetTask=Task{[weak self] in
   let asset=AVURLAsset(url:clip.url)
   do{
    guard let track=try await asset.loadTracks(withMediaType:.video).first else{throw LabError(message:"没有视频轨道")}
    _ = try await asset.load(.duration)
    _ = try await track.load(.naturalSize,.preferredTransform,.nominalFrameRate)
   }catch{
    guard let self,!Task.isCancelled,self.revision==token,self.active==clip.id else{return}
    self.assetTask=nil
    if let i=self.clips.firstIndex(where:{$0.id==clip.id}){self.clips[i].status="素材离线"}
    self.message="素材离线或无法解码，请重新链接原片";return
   }
   guard let self,!Task.isCancelled,self.revision==token,self.active==clip.id else{return}
   let item=AVPlayerItem(asset:asset)
   item.appliesPerFrameHDRDisplayMetadata=false
   item.videoComposition=self.renderer.composition(asset:asset,grade:self.grade,seed:clipSeed(clip.id),preview:self.previewEdge,bypass:self.bypass,live:self.live,previewOutput:self.previewOutput)
   self.assetTask=nil
   self.player.replaceCurrentItem(with:item)
   self.playerObservation=item.observe(\.status,options:[.initial,.new]){[weak self] item,_ in
    if item.status == .failed{Task{@MainActor in guard self?.player.currentItem === item else{return};self?.errorMessage=item.error?.localizedDescription ?? "播放失败"}}
   }
   if self.currentTime>0{self.queueSeek(CMTime(seconds:self.currentTime,preferredTimescale:60000))}
   if self.scopeVisible{self.scheduleScope()}
  }
 }
 func scheduleScope(){
  compositionTask?.cancel();scopeTask?.cancel()
  guard scopeVisible,!isPlaying,!isExporting,activeClip?.offline==false else{return}
  compositionTask=Task{[weak self] in
   do{try await Task.sleep(nanoseconds:330_000_000)}catch{return}
   guard let self,!Task.isCancelled,self.scopeVisible,let clip=self.activeClip else{return}
   self.refreshScope(clip:clip,grade:self.grade,time:self.currentTime,token:self.revision)
  }
 }
 func refreshScope(clip:Clip,grade:Grade,time:Double,token:Int) {
  scopeTask?.cancel();scopeRevision &+= 1
  let scopeToken=scopeRevision,edge=previewEdge,original=bypass
  scopeTask=Task.detached(priority:.utility) { [weak self] in
   do {
    let frame=try FrameReader.read(clip.url,seconds:time)
    try Task.checkCancellation()
    let renderer=FilmRenderer.shared
    let image=try renderer.render(FrameReader.image(frame,grade:grade),grade:grade,time:frame.seconds,seed:clipSeed(clip.id),maxEdge:edge,bypass:original)
    try Task.checkCancellation()
    let size=FrameLayout.size(source:CGSize(width:clip.width,height:clip.height),grade:grade,maxEdge:edge)
    let final=FrameLayout.apply(image,grade:grade,size:size)
    let target=ColorPipeline.shared.monitor(final,grade:grade).transformed(by:CGAffineTransform(scaleX:256/size.width,y:144/size.height))
    var bytes=[UInt8](repeating:0,count:256*144*4)
    renderer.context.render(target,toBitmap:&bytes,rowBytes:256*4,bounds:CGRect(x:0,y:0,width:256,height:144),format:.RGBA8,colorSpace:renderer.srgb)
    var bins=Array(repeating:Array(repeating:0.0,count:128),count:3)
    for p in stride(from:0,to:bytes.count,by:4){for c in 0..<3 {bins[c][Int(bytes[p+c])/2]+=1}}
    let maxV=bins.flatMap{$0}.max() ?? 1
    bins=bins.map{$0.map{sqrt($0/max(1,maxV))}}
    await MainActor.run {guard let self,!Task.isCancelled,self.scopeVisible,self.scopeRevision==scopeToken,self.revision==token,self.grade==grade,self.active==clip.id else{return};self.histogram=bins}
   } catch {await MainActor.run{guard let self,!Task.isCancelled,self.scopeVisible,self.scopeRevision==scopeToken,self.revision==token else{return};self.message="直方图取样失败：\(error.localizedDescription)"}}
  }
 }
 func togglePlayback() {
  guard !projectBusy,player.currentItem != nil else{return}
  if player.rate>0{player.pause();isPlaying=false}
  else{if currentTime >= (activeClip?.duration ?? 0)-0.05 {seek(0)};player.play();isPlaying=true}
 }
 // Chase the most recent scrub position with one outstanding precise seek.
 // Replacing an in-flight seek for every mouse event starves long-GOP media.
 func queueSeek(_ target:CMTime){
  guard target.isNumeric,let item=player.currentItem else{return}
  seekGoal=target
  guard !seeking else{return}
  seeking=true
  let token=seekRevision
  player.seek(to:target,toleranceBefore:.zero,toleranceAfter:.zero){[weak self,weak item] _ in
   Task{@MainActor in
    guard let self,let item,self.player.currentItem === item,self.seekRevision==token else{return}
    self.seeking=false
    if let goal=self.seekGoal,CMTimeCompare(goal,target) != 0{self.queueSeek(goal);return}
    self.seekGoal=nil
    if self.refreshWanted,let clip=self.activeClip,!self.isExporting{self.refreshWanted=false;self.replaceComposition(item,clip:clip)}
   }
  }
 }
 func seek(_ seconds:Double){
  guard !projectBusy,seconds.isFinite,let clip=activeClip else{return}
  currentTime=min(clip.duration,max(0,seconds))
  previewQueue.foregroundUntil=ProcessInfo.processInfo.systemUptime+0.2
  queueSeek(CMTime(seconds:currentTime,preferredTimescale:60000))
  scheduleScope()
 }
 func step(_ sign:Double){guard !projectBusy else{return};player.pause();isPlaying=false;seek(min(activeClip?.duration ?? 0,max(0,currentTime+sign/max(1,activeClip?.fps ?? 24))))}
 func persist(){
  guard !persistenceBlocked else{return};saveTask?.cancel();let snapshot=projectSnapshot()
  saveTask=Task{try? await Task.sleep(nanoseconds:500_000_000);guard !Task.isCancelled,currentProjectID==snapshot.id else{return};do{try writeProject(snapshot,makeActive:true)}catch{errorMessage="自动保存失败：\(error.localizedDescription)"}}
 }
 func saveProject(){guard !projectBusy else{return};let p=NSSavePanel();p.nameFieldStringValue=projectName+".filmlab";if p.runModal() == .OK,let u=p.url{do{try flushProject();try JSONEncoder().encode(projectSnapshot()).write(to:u,options:.atomic);message="工程副本已保存"}catch{errorMessage=error.localizedDescription}}}
 func openProject(){guard !projectBusy else{return};let p=NSOpenPanel();p.allowedContentTypes=[UTType(filenameExtension:"filmlab") ?? .json];if p.runModal() == .OK,let u=p.url{do{try openProjectFile(u)}catch{errorMessage=error.localizedDescription}}}
 func savePreset(){let p=NSSavePanel();p.nameFieldStringValue="我的配方.filmgrade";if p.runModal() == .OK,let u=p.url{do{try JSONEncoder().encode(grade).write(to:u,options:.atomic)}catch{errorMessage=error.localizedDescription}}}
 func loadPreset(){let p=NSOpenPanel();if p.runModal() == .OK,let u=p.url{do{let g=try JSONDecoder().decode(Grade.self,from:Data(contentsOf:u));guard g.curve.count==5,g.hue.count==8,g.sat.count==8,g.lum.count==8 else{throw LabError(message:"配方结构无效")};change(g)}catch{errorMessage=error.localizedDescription}}}
 func loadLUT(){let p=NSOpenPanel();p.allowedContentTypes=[UTType(filenameExtension:"cube") ?? .plainText];if p.runModal() == .OK,let u=p.url{do{
  let text=try String(contentsOf:u,encoding:.utf8);var size=0;var values:[Float]=[]
  for raw in text.components(separatedBy:.newlines){let line=raw.components(separatedBy:"#")[0].trimmingCharacters(in:.whitespaces);let parts=line.split(whereSeparator:{$0==" " || $0=="\t"});if parts.first=="LUT_3D_SIZE",parts.count==2{size=Int(parts[1]) ?? 0};if parts.first=="DOMAIN_MIN",parts.dropFirst().contains(where:{Double($0) != 0}){throw LabError(message:"只支持 DOMAIN_MIN 0 0 0 的 LUT")};if parts.first=="DOMAIN_MAX",parts.dropFirst().contains(where:{Double($0) != 1}){throw LabError(message:"只支持 DOMAIN_MAX 1 1 1 的 LUT")};if parts.count==3,let r=Float(parts[0]),let g=Float(parts[1]),let b=Float(parts[2]),r.isFinite,g.isFinite,b.isFinite{values += [r,g,b,1]}}
  guard (2...65).contains(size),values.count==size*size*size*4 else{throw LabError(message:"需要有效的 2–65 阶 3D .cube LUT")}
  var g=grade;g.lutSize=size;g.lutData=values.withUnsafeBytes{Data($0)};g.lutName=u.deletingPathExtension().lastPathComponent;change(g)
 }catch{errorMessage=error.localizedDescription}}}
 func snapshot(){guard let clip=activeClip else{return};let panel=NSSavePanel();panel.nameFieldStringValue="\(clip.url.deletingPathExtension().lastPathComponent)_调色.png";guard panel.runModal() == .OK,let url=panel.url else{return};let g=grade,t=currentTime;Task.detached{[weak self] in do{let frame=try FrameReader.read(clip.url,seconds:t);let renderer=FilmRenderer.shared;let image=try renderer.render(FrameReader.image(frame,grade:g),grade:g,time:frame.seconds,seed:clipSeed(clip.id));let result=FrameLayout.apply(image,grade:g,size:FrameLayout.size(source:CGSize(width:clip.width,height:clip.height),grade:g));try renderer.context.writePNGRepresentation(of:ColorPipeline.shared.monitor(result,grade:g),to:url,format:.RGBA16,colorSpace:renderer.srgb);await MainActor.run{self?.message="当前帧已保存为 SDR PNG"}}catch{await MainActor.run{self?.errorMessage=error.localizedDescription}}}}
 func beginExport() {
  guard !projectBusy else{return}
  var targets=clips.filter {selected.contains($0.id)}
  if selected.isEmpty,let current=activeClip{targets=[current]}
  guard !targets.isEmpty else {errorMessage="没有待导出的视频";return}
  let p=NSOpenPanel();p.canChooseFiles=false;p.canChooseDirectories=true;p.canCreateDirectories=true;p.prompt="导出到此文件夹"
  guard p.runModal() == .OK,let folder=p.url else{return}
  let format=exportFormat
  Task {await runExport(targets:targets,folder:folder,format:format)}
 }
 func runExport(targets:[Clip],folder:URL,format:String,revealFolder:Bool=true,keepBusy:Bool=false,preserveTimecode:Bool=false,timecodes:[String:CMTime]=[:],journal:ExportJournal?=nil) async {
  guard !projectBusy else{return}
  lastOutputs=[:]
  showExport=false;player.pause();isPlaying=false;thumbnailTask?.cancel();compositionTask?.cancel();isExporting=true;cancelled=false;muxCancellation.set(false);errorMessage=nil
   var success=0;var failures:[String]=[]
   let totalDuration=max(0.01,targets.reduce(0){$0+max(0.01,$1.duration)});var completedDuration=0.0
   for (index,clip) in targets.enumerated() {
    if cancelled{break}
    defer{completedDuration+=max(0.01,clip.duration)}
    exportLabel="\(index+1) / \(targets.count) · \(clip.name)"
    let asset=AVURLAsset(url:clip.url)
    if clip.grade.outputSpace != "sdr",format=="H.264"{if let i=clips.firstIndex(where:{$0.id==clip.id}){clips[i].status="导出失败"};failures.append("\(clip.name)：HDR 请使用 HEVC 或 ProRes");try? journal?.failed(clip,error:"HDR 请使用 HEVC 或 ProRes");continue}
    let preset=format=="ProRes 422" ? AVAssetExportPresetAppleProRes422LPCM : (format=="HEVC" ? AVAssetExportPresetHEVCHighestQuality:AVAssetExportPresetHighestQuality)
    let ext=format=="ProRes 422" || preserveTimecode ? "mov":"mp4"
    let base=clip.url.deletingPathExtension().lastPathComponent+"_FilmLab"
    var output=folder.appendingPathComponent(base+"."+ext);var n=2
    while FileManager.default.fileExists(atPath:output.path) {output=folder.appendingPathComponent(base+"_\(n)."+ext);n+=1}
    if cancelled{break}
    let staging=folder.appendingPathComponent(".filmlab-\(UUID().uuidString)."+ext)
    let remux=folder.appendingPathComponent(".filmlab-tc-\(UUID().uuidString).mov")
    var encodedReady=false
    do {
     if let journal {
      if let reusable=try journal.reusable(clip){
       let cancellation=muxCancellation
       let checked=try await Task.detached{try MediaIntegrity.compare(MediaTiming.read(clip.url,cancellation:cancellation),MediaTiming.read(reusable,cancellation:cancellation),name:clip.name)}.value
       try journal.verified(clip,output:reusable,report:checked);lastOutputs[ExchangeXML.canonical(clip.path)]=reusable;success+=1
       if let i=clips.firstIndex(where:{$0.id==clip.id}){clips[i].status="已验证 · 跳过"};exportProgress=(completedDuration+clip.duration)/totalDuration;continue
      }
      try journal.checkSource(clip)
     }
     let sourceStamp=try FileStamp.read(clip.url)
     guard FileManager.default.fileExists(atPath:clip.path),let track=try await asset.loadTracks(withMediaType:.video).first else{throw LabError(message:"素材离线或没有可读取的视频轨道")}
     let natural=try await track.load(.naturalSize)
     guard natural.width>0,natural.height>0 else{throw LabError(message:"视频尺寸无效")}
     let recovery=journal.flatMap{j in j.job.entries.first{$0.clip.id==clip.id}?.recovery}.map{folder.appendingPathComponent("NeedsReview").appendingPathComponent($0)}
     try journal?.begin(clip,output:output)
     if let recovery,FileManager.default.fileExists(atPath:recovery.path){
      try FileManager.default.copyItem(at:recovery,to:staging)
      do{let cancellation=muxCancellation;_ = try await Task.detached{try MediaIntegrity.compare(MediaTiming.read(clip.url,cancellation:cancellation),MediaTiming.read(staging,cancellation:cancellation),name:clip.name,allowTerminalHold:true)}.value;encodedReady=true}
      catch{if cancelled{throw error};try FileManager.default.removeItem(at:staging);message="暂存文件未通过校验，重新编码当前素材"}
     }
     if !encodedReady {
     try ExportDisk.requireSpace(folder,minimum:512*1024*1024)
     guard let exporter=AVAssetExportSession(asset:asset,presetName:preset) else{throw LabError(message:"无法创建编码器")}
     session=exporter;exporter.outputURL=staging;exporter.outputFileType=format=="ProRes 422" || preserveTimecode ? .mov:.mp4
     exporter.videoComposition=renderer.composition(asset:asset,grade:clip.grade,seed:clipSeed(clip.id))
     exporter.shouldOptimizeForNetworkUse=format != "ProRes 422"
     if let i=clips.firstIndex(where:{$0.id==clip.id}){clips[i].status="正在导出"}
     var stalled=false;var diskError:String?
     let startDuration=completedDuration
     let progressTask=Task {var previous:Float = -1;var changed=Date();var diskChecked=Date.distantPast;while !Task.isCancelled {
      if Date().timeIntervalSince(diskChecked)>3{diskChecked=Date();do{try ExportDisk.requireSpace(folder,minimum:256*1024*1024)}catch{diskError=error.localizedDescription;exporter.cancelExport();break}}
      let p=exporter.progress;exportProgress=(startDuration+Double(p)*max(0.01,clip.duration))/totalDuration
      if p>previous{previous=p;changed=Date()}else if Date().timeIntervalSince(changed)>300{stalled=true;exporter.cancelExport();break}
      try? await Task.sleep(nanoseconds:200_000_000)
     }}
     await withCheckedContinuation { (c:CheckedContinuation<Void,Never>) in exporter.exportAsynchronously{c.resume()} }
     progressTask.cancel()
     if let diskError{throw LabError(message:diskError)}
     if stalled{throw LabError(message:"编码器连续5分钟无进度，任务已保存，可继续未完成素材")}
     guard exporter.status == .completed else{throw exporter.error ?? LabError(message:cancelled ? "已取消":"编码失败")}
     encodedReady=true
     }
     guard !cancelled else{throw LabError(message:"已取消")}
     exportLabel="逐帧校验 · \(index+1) / \(targets.count) · \(clip.name)"
     let start:CMTime?=preserveTimecode ? (try timecodes[ExchangeXML.canonical(clip.path)] ?? TimecodeMuxer.read(asset)):nil
     let report=try await MediaIntegrity.finish(source:clip.url,rendered:staging,remux:remux,timecode:start,cancellation:muxCancellation)
     let checks=folder.appendingPathComponent("Validation",isDirectory:true);try FileManager.default.createDirectory(at:checks,withIntermediateDirectories:true)
     try JSONEncoder().encode(report).write(to:checks.appendingPathComponent(output.lastPathComponent+".json"),options:.atomic)
     guard !cancelled else{throw LabError(message:"已取消")}
     guard try sourceStamp==FileStamp.read(clip.url) else{throw LabError(message:"导出期间原文件发生改变，未交接此文件")}
     try FileManager.default.moveItem(at:staging,to:output)
     try journal?.verified(clip,output:output,report:report)
     if let recovery{try? FileManager.default.removeItem(at:recovery)}
     lastOutputs[ExchangeXML.canonical(clip.path)]=output
     success+=1;if let i=clips.firstIndex(where:{$0.id==clip.id}){clips[i].status="已导出"}
    } catch {
     var savedRecovery:String?
     if encodedReady,FileManager.default.fileExists(atPath:staging.path){
      let review=folder.appendingPathComponent("NeedsReview",isDirectory:true),name=clip.id.uuidString+"-"+UUID().uuidString.prefix(6)+"."+ext
      do{try FileManager.default.createDirectory(at:review,withIntermediateDirectories:true);try FileManager.default.moveItem(at:staging,to:review.appendingPathComponent(name));savedRecovery=name}catch{failures.append("保留编码文件失败：\(error.localizedDescription)")}
     }
     do{try journal?.failed(clip,error:error.localizedDescription,recovery:savedRecovery)}catch{failures.append("任务记录写入失败：\(error.localizedDescription)")}
     try? FileManager.default.removeItem(at:staging);try? FileManager.default.removeItem(at:remux)
     if let i=clips.firstIndex(where:{$0.id==clip.id}){clips[i].status=cancelled ? "已取消":"导出失败"}
     if !cancelled{failures.append("\(clip.name)：\(error.localizedDescription)")}
    }
   }
   session=nil
   if !targets.isEmpty{
    // The next task is interactive. Return the offline encode's pool and upload buffer.
    let r=FilmRenderer.shared
    await Task.detached(priority:.utility){r.reclaimScratch()}.value
   }
   isExporting=keepBusy;exportProgress=0;message="\(cancelled ? "队列已取消" : "导出完成") · 成功 \(success) 条";persist()
   if !failures.isEmpty{errorMessage=failures.joined(separator:"\n")}
   if success>0 && revealFolder{NSWorkspace.shared.open(folder)}
 }
 func cancelExport(){cancelled=true;muxCancellation.set(true);session?.cancelExport()}
}
