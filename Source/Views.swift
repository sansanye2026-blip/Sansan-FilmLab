import SwiftUI
import AVKit
import AppKit

struct FilmLabView:View {
 @StateObject var store=LabStore(storageDirectory:Self.testStateDirectory)
 static var testStateDirectory:URL?{let a=CommandLine.arguments;guard let i=a.firstIndex(of:"--state-dir"),i+1<a.count else{return nil};return URL(fileURLWithPath:a[i+1],isDirectory:true)}
 @State var tab=0
 @State var materialTab=0
 @State var confirmSync=false
 @State var confirmRemove=false
 @State var confirmReset=false
 @State var versions=false
 @State var focusMode=false
 @State var grid=false
 @State var stripOpen=true
 @State var guides=false
 @State var left=true
 @State var right=true
 @State var pan=CGSize.zero
 @State var dragOrigin=CGSize.zero
 @State var clipQuery=""
 @State var clipFilter=0
 @State var thumbSize=180.0
 @AppStorage("studio.leftWidth") var leftWidth=268.0
 @AppStorage("studio.rightWidth") var rightWidth=320.0
 var body:some View {
  attachedWorkspace
   .background(canvasColor).foregroundStyle(.white.opacity(0.9)).preferredColorScheme(.dark).tint(amber)
   .frame(minWidth:1100,minHeight:680)
   .modifier(WorkspaceEvents(store:store))
 }
 var attachedWorkspace:some View {
  workspace
   .sheet(isPresented:$store.showExport){exportSheet}
   .sheet(isPresented:$store.showExchange){exchangeSheet}
   .sheet(isPresented:$store.showCrop){CropEditor(store:store)}
   .sheet(isPresented:$store.showAbout){aboutSheet}
   .sheet(isPresented:$store.showProjectHub,onDismiss:{store.completeProjectHubAction()}){ProjectHub(store:store)}
   .sheet(isPresented:$confirmSync){SyncSheet(store:store)}
   .sheet(isPresented:$versions){VersionSheet(store:store)}
   .confirmationDialog("从工程中移除 \(store.selected.count) 条视频？原文件保留，工程中的调色和版本将一并移除。",isPresented:$confirmRemove,titleVisibility:.visible){
    Button("从工程移除",role:.destructive){store.removeSelected()}
    Button("取消",role:.cancel){}
   }
   .confirmationDialog("重置当前视频的调色与构图？输入与输出色彩空间保持不变。",isPresented:$confirmReset,titleVisibility:.visible){
    Button("重置当前视频"){store.lastHistory = .distantPast;store.reset()};Button("取消",role:.cancel){}
   }
   .onChange(of:store.currentProjectID){_,_ in grid=false;clipQuery="";clipFilter=0}
   .onChange(of:store.clips.count){_,n in if n==0{grid=false}}
   .background{Button(""){grid=false;focusMode.toggle()}.keyboardShortcut(.return,modifiers:.command).hidden()}
 }
 var workspace:some View {
  VStack(spacing:0){
   if !focusMode{header;hairline.frame(height:1)}
   GeometryReader{geo in
    let room=max(530.0,Double(geo.size.width)-452.0)
    let lw=left && !focusMode && !grid ? min(max(237,leftWidth),room-292):0
    let rw=right && !focusMode && !grid ? min(max(292,rightWidth),room-lw):0
    HStack(spacing:0){
     if lw>0{library.frame(width:lw);PanelGrip(width:$leftWidth,limits:237...380)}
     center.frame(maxWidth:.infinity,maxHeight:.infinity)
     if rw>0{PanelGrip(width:$rightWidth,limits:292...440,right:true);inspector.frame(width:rw)}
    }
   }
   if !focusMode || store.isExporting{hairline.frame(height:1);footer}
  }
 }
 var header:some View {
  HStack(spacing:11){
   HStack(spacing:8){
    Image(nsImage:NSApplication.shared.applicationIconImage).resizable().frame(width:35,height:35)
    VStack(alignment:.leading,spacing:1){
     Text("FILM LAB").font(.system(size:13,weight:.bold,design:.rounded)).tracking(1.5)
     Text("S A N S A N").font(.system(size:8.5,weight:.semibold)).tracking(1.2).foregroundStyle(muted)
    }
   }.padding(.trailing,3)
   Divider().frame(height:24)
   exchangeMenu
   projectSelector.font(.system(size:12,weight:.medium))
   if store.interchange == nil{
    Button{store.importPanel()}label:{Label("添加视频",systemImage:"plus")}.buttonStyle(LabButton()).disabled(store.projectBusy)
   }else{
    Button{store.showExchangeDialog(roundTrip:true)}label:{Label("返回剪辑软件",systemImage:"arrow.up.right.square")}.buttonStyle(LabButton()).disabled(store.projectBusy || store.clips.isEmpty)
   }
   Spacer(minLength:6)
   HStack(spacing:1){
    StudioIcon("sidebar.left","材料栏",active:left && !grid){if grid{grid=false;left=true}else{left.toggle()}}
    StudioIcon("sidebar.right","调色栏",active:right && !grid){if grid{grid=false;right=true}else{right.toggle()}}
    Divider().frame(height:18).padding(.horizontal,6)
    StudioIcon("arrow.uturn.backward","撤销调色  ⌘Z"){store.undo()}.disabled(store.undoStack.isEmpty || !ready)
    StudioIcon("arrow.uturn.forward","重做调色  ⇧⌘Z"){store.redo()}.disabled(store.redoStack.isEmpty || !ready)
   }
   Menu{
    Button("管理调色版本…"){versions=true}
    Divider()
    Button("保存为配方…"){store.savePreset()}
    Button("载入配方…"){store.lastHistory = .distantPast;store.loadPreset()}
   }label:{Label("配方与版本",systemImage:"square.stack.3d.up")}.fixedSize().menuStyle(.borderlessButton).disabled(!ready).font(.system(size:12))
   Button{store.showExport=true}label:{
    Label(store.selected.isEmpty ? "导出当前":"导出所选 \(store.selected.count)",systemImage:"square.and.arrow.up")
   }.buttonStyle(LabButton(primary:true)).disabled(store.active==nil || store.projectBusy)
  }.padding(.horizontal,15).frame(height:55).background(panelColor)
 }
 var inspector:some View {
  VStack(spacing:0){
   HStack(spacing:5){
    Text("调色参数").font(.system(size:13,weight:.semibold))
    Spacer()
    if store.bypass{Button("恢复调色预览"){store.bypass=false;store.schedulePreview()}.font(.caption).buttonStyle(.borderless)}
    StudioIcon("clock.arrow.circlepath","保存和恢复调色版本"){versions=true}
    StudioIcon("arrow.counterclockwise","重置当前视频"){confirmReset=true}
   }.padding(.horizontal,13).frame(height:42)
   StudioTabs(names:["胶片暗房","精细校色","局部 / LUT"],selection:$tab).padding(.horizontal,11).padding(.bottom,10)
   hairline.frame(height:1)
   ScrollView{
    VStack(spacing:0){if tab==0{darkroom}else if tab==1{correction}else{local}}.padding(.bottom,20)
   }.id("\(String(describing:store.active))-\(tab)").font(.system(size:11.5)).controlSize(.small)
  }.background(panelColor).disabled(!ready)
 }
 func section<C:View>(_ index:String,_ title:String,@ViewBuilder content:@escaping ()->C)->some View {
  StudioSection(index,title,content:content)
 }
 func control(_ title:String,_ value:Binding<Double>,_ range:ClosedRange<Double>,_ unit:String="",digits:Int=2)->some View {LabSlider(title:title,value:value,range:range,unit:unit,digits:digits)}
 var footer:some View {
  HStack(spacing:8){
   if store.isImporting{ProgressView().controlSize(.mini)}
   else{Circle().fill(store.isExporting ? amber:Color.green.opacity(0.75)).frame(width:5,height:5)}
   Text(store.isExporting ? store.exportLabel:store.message).lineLimit(1)
   if store.isExporting{
    ProgressView(value:store.exportProgress).frame(width:160)
    Text("\(Int(store.exportProgress*100))%")
    Button("取消"){store.cancelExport()}.buttonStyle(.borderless)
   }
   Spacer()
   if let offline=store.clips.first(where:{$0.offline}){
    Button("离线 \(store.clips.filter{$0.offline}.count) · 重新链接"){store.relink(offline)}.buttonStyle(.borderless).foregroundStyle(amber).disabled(store.projectBusy)
   }
   Text("SPEKTRALAB   /   METAL").tracking(1).font(.system(size:9.5,weight:.medium))
   Button{store.showAbout=true}label:{Image(systemName:"info.circle")}.buttonStyle(.plain)
  }.font(.system(size:10.5)).foregroundStyle(muted).padding(.horizontal,16).frame(height:26)
 }
 var exportSheet:some View {
  let targets=store.exportTargets
  let offline=targets.filter{$0.offline}.count
  let hdr=targets.filter{$0.grade.outputSpace != "sdr"}.count
  return VStack(alignment:.leading,spacing:18){
   Text("导出视频").font(.title2.weight(.semibold))
   Text("\(store.projectName)   /   \(targets.count) 条视频   /   \(timeLabel(targets.reduce(0){$0+$1.duration}))").foregroundStyle(muted)
   ScrollView{
    LazyVStack(spacing:6){
     ForEach(targets){clip in
      HStack{Text(clip.name).lineLimit(1).truncationMode(.middle);Spacer()
       if clip.offline{Text("离线").foregroundStyle(amber)}else{
        let s=FrameLayout.size(source:CGSize(width:clip.width,height:clip.height),grade:clip.grade)
        Text("\(Int(s.width)) × \(Int(s.height))  \(clip.grade.outputSpace.uppercased())").foregroundStyle(muted)
       }
      }.font(.system(size:11)).padding(8).background(.white.opacity(0.04),in:RoundedRectangle(cornerRadius:5))
     }
    }
   }.frame(height:min(172,CGFloat(targets.count)*38))
   Picker("输出格式",selection:$store.exportFormat){
    Text("HEVC · MP4").tag("HEVC");Text("H.264 · MP4 · SDR").tag("H.264")
    Text("ProRes 422 · MOV").tag("ProRes 422")
   }
   if offline>0{Text("请先重新链接 \(offline) 条离线视频，或取消勾选。").foregroundStyle(amber)}
   if hdr>0 && store.exportFormat=="H.264"{Text("包含 HDR 视频，请使用 HEVC 或 ProRes。").foregroundStyle(amber)}
   Text("逐条按各自的调色与画幅渲染。重名文件自动编号，取消后保留已完成的视频。需要 XML 时请使用「剪辑工程」。").font(.system(size:11.5)).foregroundStyle(muted).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
   HStack{Button("取消"){store.showExport=false}.keyboardShortcut(.cancelAction);Spacer()
    Button("选择文件夹并开始"){store.beginExport()}.buttonStyle(LabButton(primary:true)).disabled(offline>0 || targets.isEmpty || hdr>0 && store.exportFormat=="H.264")
   }
  }.padding(26).frame(width:495).background(panelColor).preferredColorScheme(.dark)
 }

 var darkroom:some View {
  Group{
   section("01", "输入与曝光"){
    Picker("输入",selection:Binding(get:{store.grade.inputProfile},set:{var g=store.grade;g.inputProfile=$0;store.change(g)})){Text("自动识别 SDR / HDR").tag("auto");Text("Rec.709").tag("rec709");ForEach(ColorPipeline.shared.profiles){p in Text(p.name).tag(p.id)}}.font(.system(size:10))
    if !["auto","rec709","pq","hlg"].contains(store.grade.inputProfile){Picker("Log 码值",selection:Binding(get:{store.grade.codeRange},set:{var g=store.grade;g.codeRange=$0;store.change(g)})){Text("标准归一化").tag("native");Text("还原视频电平码值").tag("legal")}.font(.system(size:10))}
    Text("Log 通常没有可靠标签，请按拍摄设置指定曲线与色域。").font(.system(size:9)).foregroundStyle(muted)
    Picker("输出",selection:Binding(get:{store.grade.outputSpace},set:{var g=store.grade;g.outputSpace=$0;store.change(g)})){Text("SDR · Rec.709").tag("sdr");Text("HDR · PQ / BT.2020").tag("pq");Text("HDR · HLG / BT.2020").tag("hlg")}.font(.system(size:10))
    if store.grade.outputSpace != "sdr"{Text("监看：\(store.monitorLabel)。导出保持所选 HDR 编码；胶片 HDR 使用 203 nit 纸白 / 1000 nit 峰值映射。").font(.system(size:9)).foregroundStyle(muted)}
    Menu("按当前帧测光"){
     Button("均衡测光"){store.analyzeScene(meter:"balanced")};Button("中央重点"){store.analyzeScene(meter:"center")};Button("保护高光"){store.analyzeScene(meter:"protect_highlights")};Button("保护阴影"){store.analyzeScene(meter:"protect_shadows")}
    }.disabled(store.analyzing)
    control("显影前曝光",store.binding(\.filmExposure),-8...8,"EV")
    control("色温",store.binding(\.temperature),2500...12000,"K",digits:0)
    control("色调",store.binding(\.tint),-100...100)
   }
   section("02","感光材料"){
    Toggle("启用光谱胶片引擎",isOn:store.boolBinding(\.filmEnabled)).font(.system(size:11)).toggleStyle(.switch).controlSize(.mini)
    Text(store.renderer.stocks.first{$0.id==store.grade.film}?.name ?? store.grade.film).font(.system(size:12,weight:.medium)).foregroundStyle(amber)
    Text(store.filmStock?.detail ?? "").font(.system(size:9)).foregroundStyle(muted)
    control("显影反差",store.binding(\.filmGamma),0.5...2)
   }
   filmFormatPanel
   scenePanel
   if store.filmStock?.positive==true || store.grade.advanced.printMode=="scan" {
    Text("当前直接扫描，不经过相纸印相。").font(.system(size:11)).foregroundStyle(muted).padding()
   }else{section("03","印相与配光"){
    Text(store.renderer.stocks.first{$0.id==store.grade.paper}?.name ?? store.grade.paper).font(.system(size:11)).foregroundStyle(amber)
    control("印相亮度",store.binding(\.printExposure),-4...4,"EV")
    if store.grade.advanced.filterScale==1{Button("升级配光刻度（保持当前颜色）"){var g=store.grade;g.yellow /= 40;g.magenta /= 40;g.advanced.filterScale=40;store.change(g)}.font(.system(size:10))}
    control(store.filmStock?.monochrome==true ? "软调滤光":"黄色滤光",store.binding(\.yellow),-1...1)
    control(store.filmStock?.monochrome==true ? "硬调滤光":"品红滤光",store.binding(\.magenta),-1...1)
    Toggle("印相效果",isOn:store.boolBinding(\.advanced.printEffects)).font(.system(size:11))
    control("预闪",store.binding(\.preflash),0...0.2,digits:3)
    Toggle("印相眩光",isOn:store.boolBinding(\.advanced.glareOn)).font(.system(size:11))
    control("印相眩光",store.binding(\.glare),0...30)
   }
   printMaskPanel
   }
  }
 }
 var correction:some View {
  Group{
   section("01","基础校色"){
    control("印相后色温",store.binding(\.advanced.postTemperature),2500...12000,"K",digits:0)
    control("印相后色调",store.binding(\.advanced.postTint),-100...100)
    control("亮度",store.binding(\.advanced.brightness),-0.3...0.3)
    control("曝光",store.binding(\.exposure),-5...5,"EV");control("对比度",store.binding(\.contrast),0.5...1.8);control("高光压缩",store.binding(\.highlights),0...1);control("阴影提升",store.binding(\.shadows),0...1);control("黑位",store.binding(\.black),-0.15...0.15);control("白位",store.binding(\.white),-0.4...0.4);control("饱和度",store.binding(\.saturation),0...2);control("自然饱和度",store.binding(\.vibrance),-1...1)
   }
   section("02","明暗曲线"){
    PointCurvePanel(store:store)

   }
   section("03","三向色彩平衡"){
    WheelControl(title:"全局色彩平衡",r:store.binding(\.advanced.masterR),g:store.binding(\.advanced.masterG),b:store.binding(\.advanced.masterB)).frame(width:85).frame(maxWidth:.infinity)
    HStack(spacing:8){WheelControl(title:"阴影",r:store.binding(\.liftR),g:store.binding(\.liftG),b:store.binding(\.liftB));WheelControl(title:"中间调",r:store.binding(\.midR),g:store.binding(\.midG),b:store.binding(\.midB));WheelControl(title:"高光",r:store.binding(\.gainR),g:store.binding(\.gainG),b:store.binding(\.gainB))}
    Text("拖动色轮染色 · 双击归零").font(.system(size:9)).foregroundStyle(muted)
   }
   HSLPanel(store:store)
   section("05","细节"){
    control("亮度锐化",store.binding(\.sharpness),0...2);control("空间降噪",store.binding(\.denoise),0...1);control("暗角",store.binding(\.vignette),0...2)
   }
  }
 }
 var local:some View {
  Group{
   section("01","局部径向曝光"){
    Toggle("启用径向蒙版",isOn:store.boolBinding(\.maskEnabled)).font(.system(size:11)).toggleStyle(.switch).controlSize(.mini)
    control("水平位置",store.binding(\.maskX),0...1);control("垂直位置",store.binding(\.maskY),0...1);control("半径",store.binding(\.maskRadius),0.05...1);control("羽化",store.binding(\.maskFeather),0.05...1);control("局部曝光",store.binding(\.maskExposure),-3...3,"EV")
    Toggle("反转蒙版",isOn:store.boolBinding(\.maskInvert)).font(.system(size:11))
    Text("固定空间蒙版，作用于整条视频。当前版本不包含运动跟踪。").font(.system(size:10)).foregroundStyle(muted).lineSpacing(4)
   }
   section("02","自定义 3D LUT"){
    Button{store.loadLUT()}label:{Label("载入 .cube",systemImage:"square.grid.3x3")}.buttonStyle(LabButton())
    Text(store.grade.lutName.isEmpty ? "尚未载入 LUT":store.grade.lutName).font(.system(size:11)).lineLimit(2)
    control("混合强度",store.binding(\.lutMix),0...1)
    Button("移除 LUT"){var g=store.grade;g.lutData=nil;g.lutSize=0;g.lutName="";store.change(g)}.buttonStyle(.borderless).font(.system(size:10)).disabled(store.grade.lutData==nil)
    Text("此处的 LUT 位于最终校色之后，按 sRGB 输入输出解释。Log 技术转换请在「输入与曝光」中指定相机曲线。").font(.system(size:10)).foregroundStyle(muted).lineSpacing(4)
   }
   section("03","配方与批处理"){
    Button{store.savePreset()}label:{Label("保存完整调色配方",systemImage:"bookmark")}.buttonStyle(LabButton());Button{store.loadPreset()}label:{Label("载入调色配方",systemImage:"folder")}.buttonStyle(LabButton());Button{confirmSync=true}label:{Label("同步到 \(store.selected.count) 条所选视频",systemImage:"arrow.triangle.2.circlepath")}.buttonStyle(LabButton())
    Text("配方保留胶片、校色、局部曝光及 LUT。每条素材保存独立参数，导出不修改原文件。").font(.system(size:10)).foregroundStyle(muted).lineSpacing(4)
   }
  }
 }
 var aboutSheet:some View {
  VStack(alignment:.leading,spacing:18){Text("Sansan FilmLab").font(.system(size:26,weight:.light));Text("0.6.0 · 实时视频胶片暗房").foregroundStyle(amber);Text("应用与衍生引擎：GPL-3.0-or-later\nSpektraLab：Hanze Qiu / JamesQiu2005\nspektrafilm 模型与材料：Andrea Volpato\n材料配置与印相 LUT：CC BY-SA 4.0\nmetal-cpp：Apache-2.0").font(.system(size:12)).lineSpacing(6);Text("开源引擎提交：cb4a6ef8c8041dfd54b3993c35f37f46c991ca22\n本项目为独立衍生应用，并非 SpektraLab 官方版本。").font(.system(size:10)).foregroundStyle(muted);HStack{Button("查看许可"){NSWorkspace.shared.open(Bundle.main.resourceURL!.appendingPathComponent("Licenses"))};Spacer();Button("完成"){store.showAbout=false}}}.padding(30).frame(width:480).background(panelColor)
 }
}
struct WorkspaceEvents:ViewModifier {
 @ObservedObject var store:LabStore
 @State var dropTarget=false
 @State var started=false
 func body(content:Content)->some View{
  content
   .background{shortcuts}
   .onAppear{guard !started else{return};started=true;store.start();if CommandLine.arguments.contains("--demo"),let u=Bundle.main.url(forResource:"Demo",withExtension:"mp4"){store.importURLs([u])};if let i=CommandLine.arguments.firstIndex(of:"--open"),CommandLine.arguments.count>i+1 {store.importURLs([URL(fileURLWithPath:CommandLine.arguments[i+1])])}}
   .onDrop(of:["public.file-url"],isTargeted:$dropTarget){providers in
    Task{@MainActor in
     var urls=[URL]();for p in providers{let url:URL?=await withCheckedContinuation{c in _=p.loadObject(ofClass:URL.self){url,_ in c.resume(returning:url)}};if let url{urls.append(url)}}
     if urls.count==1,let url=urls.first,["xml","fcpxml","fcpxmld"].contains(url.pathExtension.lowercased()){do{try await store.createEditingProject(url)}catch{store.errorMessage=error.localizedDescription}}else{store.importURLs(urls)}
    };return true
   }
   .overlay{if dropTarget{RoundedRectangle(cornerRadius:14).stroke(amber,lineWidth:3).padding(6).allowsHitTesting(false)}}
   .alert("无法完成操作",isPresented:Binding(get:{store.errorMessage != nil},set:{if !$0{store.errorMessage=nil}})){Button("知道了"){store.errorMessage=nil}}message:{Text(store.errorMessage ?? "")}

 }
 var shortcuts:some View {
  Color.clear
   .onChange(of:store.pairPaper){_,_ in store.prepareFilmThumbnails()}
   .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)){_ in
    if started && !store.persistenceBlocked && store.saveTask != nil{try? store.flushProject()}
   }
   .background{Button(""){store.importPanel()}.keyboardShortcut("o").hidden().disabled(store.interchange != nil)}
   .background{Button(""){store.saveProject()}.keyboardShortcut("s").hidden()}
   .background{Button(""){store.undo()}.keyboardShortcut("z").hidden()}
   .background{Button(""){store.redo()}.keyboardShortcut("z",modifiers:[.command,.shift]).hidden()}
 }
}
struct HistogramView:View {
 let bins:[[Double]]
 var body:some View {Canvas{ctx,size in
  for i in 0...4{var p=Path();p.move(to:CGPoint(x:Double(i)*size.width/4,y:0));p.addLine(to:CGPoint(x:Double(i)*size.width/4,y:size.height));ctx.stroke(p,with:.color(.white.opacity(0.06)),lineWidth:1)}
  for (channel,color) in [Color.red,Color.green,Color.blue].enumerated(){var p=Path();p.move(to:CGPoint(x:0,y:size.height));for i in 0..<bins[channel].count{p.addLine(to:CGPoint(x:Double(i)*size.width/127,y:size.height*(1-bins[channel][i])))};p.addLine(to:CGPoint(x:size.width,y:size.height));p.closeSubpath();ctx.fill(p,with:.color(color.opacity(0.2)));ctx.stroke(p,with:.color(color.opacity(0.65)),lineWidth:0.7)}
 }}
}
struct CurveEditor:View {
 @Binding var values:[Double]
 var body:some View {GeometryReader{geo in Canvas{ctx,size in
  for i in 0...4{var p=Path();p.move(to:CGPoint(x:Double(i)*size.width/4,y:0));p.addLine(to:CGPoint(x:Double(i)*size.width/4,y:size.height));p.move(to:CGPoint(x:0,y:Double(i)*size.height/4));p.addLine(to:CGPoint(x:size.width,y:Double(i)*size.height/4));ctx.stroke(p,with:.color(.white.opacity(0.07)),lineWidth:1)}
  var p=Path();for i in 0..<5{let point=CGPoint(x:Double(i)*size.width/4,y:(1-values[i])*size.height);if i==0{p.move(to:point)}else{p.addLine(to:point)};ctx.fill(Path(ellipseIn:CGRect(x:point.x-3,y:point.y-3,width:6,height:6)),with:.color(amber))};ctx.stroke(p,with:.color(amber),lineWidth:1.5)
 }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{v in let i=min(4,max(0,Int((v.location.x/geo.size.width*4).rounded())));values[i]=min(1,max(0,1-v.location.y/geo.size.height))})}.background(.black.opacity(0.25)).clipShape(RoundedRectangle(cornerRadius:4))}
}
struct WheelControl:View {
 let title:String;@Binding var r:Double;@Binding var g:Double;@Binding var b:Double
 var body:some View {VStack(spacing:7){GeometryReader{geo in
  ZStack{Circle().fill(AngularGradient(colors:[.red,.yellow,.green,.cyan,.blue,.purple,.red],center:.center)).opacity(0.7);Circle().fill(RadialGradient(colors:[panelColor,.clear],center:.center,startRadius:0,endRadius:geo.size.width/2));Circle().stroke(.white.opacity(0.15),lineWidth:1);Circle().stroke(.white,lineWidth:1.5).frame(width:7,height:7).offset(x:(r-(g+b)/2)*geo.size.width*1.2,y:(b-g)*geo.size.width)}
  .contentShape(Circle()).gesture(DragGesture(minimumDistance:0).onChanged{v in let x=(v.location.x/geo.size.width-0.5)*2,y=(v.location.y/geo.size.height-0.5)*2;let radius=min(1,sqrt(x*x+y*y));let angle=atan2(y,x);r=cos(angle)*radius*0.18;g=cos(angle+2.0944)*radius*0.18;b=cos(angle-2.0944)*radius*0.18}).onTapGesture(count:2){r=0;g=0;b=0}
 }.frame(height:73);Text(title).font(.system(size:9)).foregroundStyle(muted)}}
}
struct HSLPanel:View {
 @ObservedObject var store:LabStore;@State var sector=0
 let names=["红","橙黄","绿","青绿","青","蓝","紫","品红"]
 var body:some View {VStack(alignment:.leading,spacing:13){Text("04  色相 / 饱和度 / 明度").font(.system(size:11,weight:.semibold));HStack(spacing:9){ForEach(0..<8){i in Circle().fill(Color(hue:Double(i)/8,saturation:0.8,brightness:0.9)).frame(width:20,height:20).overlay{Circle().stroke(sector==i ? .white:.clear,lineWidth:2).padding(-3)}.onTapGesture{sector=i}}};Text(names[sector]).font(.system(size:10)).foregroundStyle(muted);LabSlider(title:"色相",value:store.arrayBinding(\.hue,sector),range: -0.15...0.15);LabSlider(title:"饱和度",value:store.arrayBinding(\.sat,sector),range: -1...1);LabSlider(title:"明度",value:store.arrayBinding(\.lum,sector),range: -1...1)}.padding(13).background(.white.opacity(0.025),in:RoundedRectangle(cornerRadius:7))}
}

struct FrameSwatch:View {
 let style:String
 var thumb:NSImage?=nil
 var body:some View {GeometryReader{g in ZStack{
  Rectangle().fill(style=="paper" || style=="instant" ? Color(red:0.92,green:0.9,blue:0.84):.black)
  let inset:CGFloat=style=="none" ? 0:6
  let extra:CGFloat=style=="instant" ? 7:0
  Group{
   if let thumb{Image(nsImage:thumb).resizable().scaledToFill()}
   else{LinearGradient(colors:[.teal.opacity(0.8),.orange.opacity(0.7)],startPoint:.topLeading,endPoint:.bottomTrailing)}
  }.frame(width:max(2,g.size.width-inset*2),height:max(2,g.size.height-inset*2-extra)).clipped().offset(y:-extra/2)
  if style=="negative"{Text("FILM   01").font(.system(size:4,design:.monospaced)).foregroundStyle(amber).frame(maxHeight:.infinity,alignment:.top)}
  if style=="film35" || style=="negative"{HStack{VStack(spacing:5){ForEach(0..<6){_ in RoundedRectangle(cornerRadius:1).fill(amber).frame(width:4,height:4)}};Spacer();VStack(spacing:5){ForEach(0..<6){_ in RoundedRectangle(cornerRadius:1).fill(amber).frame(width:4,height:4)}}}.padding(.horizontal,2)}
 }}.clipShape(RoundedRectangle(cornerRadius:3))}
}
