import SwiftUI
import AppKit

extension LabStore {
 func textBinding(_ key:WritableKeyPath<Grade,String>)->Binding<String>{Binding(get:{self.grade[keyPath:key]},set:{var g=self.grade;g[keyPath:key]=$0;self.change(g)})}
 var outputSize:CGSize{FrameLayout.size(source:CGSize(width:activeClip?.width ?? 1920,height:activeClip?.height ?? 1080),grade:grade)}
}
extension FilmLabView {
 var filmFormatPanel:some View {
  Group {
   section("02b","胶片尺寸与质感") {
    if store.grade.frameStyle=="negative" { Text("真实片边已按所选片门确定物理尺寸。").foregroundStyle(muted) } else { filmSizeControls }
    Toggle("胶片颗粒",isOn:store.boolBinding(\.advanced.grainOn))
    if store.grade.advanced.grainOn {
     LabSlider(title:"颗粒强度",value:store.binding(\.grain),range:0...2,resetValue:0.35)
     LabSlider(title:"颗粒柔化",value:store.binding(\.advanced.optics.grainSoftness),range:0...16,unit:"µm")
      .disabled(store.grade.grain==0)
    }
    Toggle("光晕与乳剂散射",isOn:store.boolBinding(\.advanced.halationOn))
    if store.grade.advanced.halationOn {
     LabSlider(title:"光晕强度",value:store.binding(\.halation),range:0...4,resetValue:1)
     LabSlider(title:"乳剂散射",value:store.binding(\.scatter),range:0...1,resetValue:1)
     if store.grade.film=="cinestill_800t" {
      Text("CineStill 800T 已移除防光晕层").foregroundStyle(muted)
     } else {
      Toggle("保留防光晕层",isOn:store.boolBinding(\.advanced.antiHalation))
     }
     if store.grade.film=="cinestill_800t" || !store.grade.advanced.antiHalation {
      LabSlider(title:"反射高光余量",value:store.binding(\.advanced.optics.headroom),range:0...8,unit:"EV",resetValue:4)
       .disabled(store.grade.halation==0)
     }
    }
    LabSlider(title:"层间作用",value:store.binding(\.couplers),range:0...4,resetValue:1)
   }.font(.system(size:11)).toggleStyle(.switch).controlSize(.mini).disabled(!store.grade.filmEnabled)
   lensPanel
  }
 }

 private var filmSizeControls:some View {
  VStack(alignment:.leading,spacing:10) {
   Picker("物理尺寸",selection:Binding(get:{store.grade.advanced.formatPreset},set:{ id in
    store.opticalEdit { g in
     g.advanced.formatPreset=id
     g.advanced.formatBase="long"
     if let f=FilmGate.formats.first(where:{$0.0==id}),id != "custom" {
      g.format=f.2
     }else{g.format=min(200,max(4,g.format))}
    }
   })) {ForEach(FilmGate.formats,id:\.0){Text($0.1).tag($0.0)}}
   if let gate=FilmGate.fixedApertures[store.grade.advanced.formatPreset] {
    HStack {
     Text("有效片门")
     Spacer()
     Text(String(format:"%g × %g mm",gate.long,gate.short))
      .font(.system(size:11,design:.monospaced)).foregroundStyle(amber)
    }
    Text("按画面比例适配片门，控制颗粒与光晕尺度。").foregroundStyle(muted)
   } else {
    Picker("基准边",selection:store.textBinding(\.advanced.formatBase)) {
     Text("长边").tag("long");Text("短边").tag("short")
    }
    LabSlider(title:"物理边长",value:Binding(get:{store.grade.format},set:{ value in
     var g=store.grade;g.format=value;g.advanced.formatPreset="custom";store.change(g)
    }),range:4...200,unit:"mm",resetValue:35)
   }
  }.disabled(store.grade.frameStyle=="negative")
   .help(store.grade.frameStyle=="negative" ? "真实片边按所选片门确定尺寸。" : "影响颗粒与光晕尺度，输出画幅由左侧构图设置决定。")
 }

 var scenePanel:some View {
  section("02d","显影前曲线与宽容度") {
   PointCurvePanel(store:store,isDecode:true)
   if store.grade.advanced.optics.decode.enabled {
    Text("在胶片曝光前调整场景亮度。横纵轴均以中灰为中心，范围 ±8 EV。")
     .font(.system(size:10)).foregroundStyle(muted)
   }
   DisclosureGroup {
    latitudeControls.padding(.top,8)
   } label:{
    HStack {
     Text("场景置位")
     Spacer()
     if store.grade.advanced.sceneOn { Text("已开启").foregroundStyle(amber) }
    }
   }.font(.system(size:11))
  }.disabled(!store.grade.filmEnabled)
 }

 private var latitudeControls:some View {
  VStack(alignment:.leading,spacing:11) {
   if store.grade.advanced.printMode=="digital" {
    Text("数字中间片保留底片范围，暂停场景置位。").foregroundStyle(muted)
   } else {
    Button(store.analyzing ? "分析中…":"按当前帧适配宽容度"){store.analyzeScene()}
     .buttonStyle(LabButton()).disabled(store.analyzing)
    Text(store.latitudeReport).font(.system(size:10)).foregroundStyle(muted)
    Toggle("使用场景置位",isOn:store.boolBinding(\.advanced.sceneOn))
     .toggleStyle(.switch).controlSize(.mini)
    if store.grade.advanced.sceneOn {
     Picker("亮度依据",selection:store.textBinding(\.advanced.sceneNorm)) {
      Text("幂平均").tag("power");Text("明度").tag("y");Text("最亮通道").tag("max")
     }
     LabSlider(title:"高光起点",value:store.binding(\.advanced.highlightKnee),range: -24...24,unit:"EV",resetValue:2)
     LabSlider(title:"高光容纳范围",value:store.binding(\.advanced.highlightRoom),range:0...24,unit:"EV",resetValue:2)
     LabSlider(title:"阴影起点",value:store.binding(\.advanced.shadowKnee),range: -24...24,unit:"EV",resetValue:-3)
     LabSlider(title:"阴影容纳范围",value:store.binding(\.advanced.shadowRoom),range:0...24,unit:"EV",resetValue:3)
     LabSlider(title:"滚降",value:store.binding(\.advanced.rolloff),range:1...4,resetValue:2)
     LabSlider(title:"最大提亮",value:store.binding(\.advanced.maxLift),range:0.25...12,unit:"EV",resetValue:4)
    }
    Text("当前帧的测量结果应用于整条视频。").font(.system(size:10)).foregroundStyle(muted)
   }
  }
 }
 var advancedFramePanel:some View {
  VStack(alignment:.leading,spacing:12){
   HStack{Text("输出画布").font(.system(size:12,weight:.semibold));Spacer();Text("\(Int(store.outputSize.width)) × \(Int(store.outputSize.height))").font(.system(size:10,design:.monospaced)).foregroundStyle(amber)}
   freeCropPanel
   LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:8){ForEach(FrameLayout.aspects,id:\.0){item in
    let selected=store.grade.aspect==item.0 && !store.grade.crop.enabled
    Button{var g=store.grade;g.aspect=item.0;g.crop.enabled=false;store.change(g)}label:{HStack{RoundedRectangle(cornerRadius:1).stroke(selected ? Color.black:Color.white.opacity(0.6),lineWidth:1.2).aspectRatio(item.2>0 ? item.2:16.0/9,contentMode:.fit).frame(width:25,height:23);Text(item.1).font(.system(size:11,weight:.semibold));Spacer(minLength:0);if selected{Image(systemName:"checkmark").font(.system(size:9,weight:.bold))}}.padding(9).foregroundStyle(selected ? .black:.white).background(selected ? amber:Color.white.opacity(0.06),in:RoundedRectangle(cornerRadius:5))}.buttonStyle(.plain)
   }}
   Picker("画面适配",selection:store.boolBinding(\.fillFrame)){Text("完整保留").tag(false);Text("裁切填满").tag(true)}.pickerStyle(.segmented).labelsHidden().disabled(store.grade.frameStyle=="negative")
   Text(store.grade.frameStyle=="negative" ? "真实片边先裁至片门，再完整置入输出画布。":"亮色细线内是最终输出；线外灰色区域不会导出。").font(.system(size:10)).foregroundStyle(muted)
   if store.grade.fillFrame || store.grade.frameStyle=="negative"{LabSlider(title:"构图 · 水平",value:store.binding(\.advanced.cropX),range: -1...1);LabSlider(title:"构图 · 垂直",value:store.binding(\.advanced.cropY),range: -1...1)}
   HStack(spacing:12) {
    Button { store.opticalEdit { $0.advanced.quarterTurns=($0.advanced.quarterTurns+3)%4 } } label:{ Image(systemName:"rotate.left") }.help("逆时针旋转 90°")
    Button { store.opticalEdit { $0.advanced.quarterTurns=($0.advanced.quarterTurns+1)%4 } } label:{ Image(systemName:"rotate.right") }.help("顺时针旋转 90°")
    Spacer()
    Toggle("水平翻转",isOn:store.boolBinding(\.advanced.flipH))
    Toggle("垂直翻转",isOn:store.boolBinding(\.advanced.flipV))
   }.font(.system(size:10)).buttonStyle(.borderless)
   Divider().padding(.vertical,4)
   Text("边框与片边").font(.system(size:12,weight:.semibold))
   ForEach(FrameLayout.styles,id:\.0){style in let selected=store.grade.frameStyle==style.0
    Button{var g=store.grade;g.frameStyle=style.0;store.change(g)}label:{HStack(spacing:10){FrameSwatch(style:style.0,thumb:store.active.flatMap{store.thumbnails[$0]}).frame(width:72,height:48).overlay{RoundedRectangle(cornerRadius:3).stroke(.white.opacity(0.25))};Text(style.1).font(.system(size:11,weight:.medium));Spacer(minLength:0);if selected{Image(systemName:"checkmark.circle.fill").foregroundStyle(amber)}}.padding(9).background(selected ? amber.opacity(0.17):.white.opacity(0.04),in:RoundedRectangle(cornerRadius:6)).overlay{RoundedRectangle(cornerRadius:6).stroke(selected ? amber:.clear,lineWidth:1.5)}}.buttonStyle(.plain)
   }
   if store.grade.frameStyle=="negative" {physicalEdgePanel}else if store.grade.frameStyle != "none"{LabSlider(title:"边框宽度",value:store.binding(\.frameWidth),range:0.02...0.14,resetValue:0.05)}
   DisclosureGroup("日期后背"){
    VStack(alignment:.leading,spacing:12){Toggle("印制日期",isOn:store.boolBinding(\.advanced.dateOn));if store.grade.advanced.dateOn{
     TextField("日期数字",text:store.textBinding(\.advanced.dateText)).textFieldStyle(.roundedBorder)
     Picker("字形",selection:store.textBinding(\.advanced.dateStyle)){Text("LCD").tag("lcd");Text("点阵").tag("dots")}
     Picker("位置",selection:store.textBinding(\.advanced.dateCorner)){Text("右下").tag("br");Text("左下").tag("bl");Text("右上").tag("tr");Text("左上").tag("tl")}
     LabSlider(title:"字号",value:store.binding(\.advanced.dateSize),range:0.4...3,resetValue:1)
     LabSlider(title:"曝光",value:store.binding(\.advanced.dateEV),range: -2...8,unit:"EV",resetValue:2)
    };Text("日期由胶片引擎曝光到画面，需启用胶片引擎。支持数字、空格和日期分隔符。").foregroundStyle(muted)}.padding(.top,10)
   }.font(.system(size:11))
  }.padding(.top,5)
 }
 var physicalEdgePanel:some View {
  VStack(alignment:.leading,spacing:12){
   if !store.grade.filmEnabled{Text("请在右侧启用光谱胶片引擎").foregroundStyle(amber)}
   Picker("片门",selection:store.textBinding(\.advanced.edgeFormat)){ForEach(FilmGate.sizes,id:\.0){Text($0.1).tag($0.0)}}
   Picker("扫描",selection:store.textBinding(\.advanced.edgeMode)){Text("连续片条").tag("strip");Text("单格片门").tag("filed")}
   Picker("门形",selection:store.textBinding(\.advanced.edgeGate)){Text("自动").tag("auto");Text("方角").tag("square");Text("圆角").tag("rounded");Text("带耳").tag("eared");Text("肩形").tag("shouldered");Text("缺口").tag("kicked")}
   Picker("齿孔",selection:store.textBinding(\.advanced.edgeHoles)){Text("透光").tag("white");Text("黑色").tag("black")}
   if ["8_super","16_super","35_4perf","65_5perf","65_15perf"].contains(store.grade.advanced.edgeFormat) {
    Text("电影片门按真实孔距曝光，不附加静态照片边码。").foregroundStyle(muted)
   } else {
    TextField("边码（留空使用胶片名称）",text:store.textBinding(\.advanced.edgeText)).textFieldStyle(.roundedBorder)
   }
   LabSlider(title:"片基雾化",value:store.binding(\.advanced.edgeFog),range:0...4)
   LabSlider(title:"漏光",value:store.binding(\.advanced.edgeLeaks),range:0...4)
   Stepper("帧号 \(store.grade.advanced.frameNumber)",value:Binding(get:{store.grade.advanced.frameNumber},set:{var g=store.grade;g.advanced.frameNumber=$0;store.change(g)}),in:0...99)
   Button("更换片门细节"){var g=store.grade;g.advanced.edgeSeed=Int.random(in:0...2147483646);store.change(g)}
   Text("真实片基与边码由开源引擎生成。片门和漏光在整条视频中固定，颗粒随帧变化。").foregroundStyle(muted)
  }.font(.system(size:10)).padding(10).background(.white.opacity(0.035),in:RoundedRectangle(cornerRadius:6))
 }
}

@MainActor final class ScopeWindow:NSObject,NSWindowDelegate {
 weak var store:LabStore?
 var panel:NSPanel?
 func toggle(_ store:LabStore){
  if let panel,panel.isVisible{panel.orderOut(nil);store.scopeVisible=false;return}
  self.store=store
  if panel==nil{
   let p=NSPanel(contentRect:NSRect(x:0,y:0,width:360,height:240),styleMask:[.titled,.closable,.resizable,.utilityWindow],backing:.buffered,defer:false)
   p.title="RGB 直方图";p.isFloatingPanel=true;p.level = .floating;p.collectionBehavior=[.fullScreenAuxiliary,.canJoinAllSpaces];p.hidesOnDeactivate=true;p.isReleasedWhenClosed=false;p.minSize=NSSize(width:280,height:190);p.delegate=self
   p.contentView=NSHostingView(rootView:ScopeContent(store:store));if let window=NSApp.mainWindow{
    let rect=window.frame
    p.setFrameTopLeftPoint(NSPoint(x:rect.midX-p.frame.width/2,y:rect.maxY-137))
   }else{p.center()}
   p.setFrameAutosaveName("FilmLab.RGB");panel=p
  }
  store.scopeVisible=true;panel?.orderFront(nil);refresh()
 }
 func refresh(){guard let s=store,let c=s.activeClip else{return};s.refreshScope(clip:c,grade:s.grade,time:s.currentTime,token:s.revision)}
 func windowWillClose(_ notification:Notification){store?.scopeVisible=false}
}
struct ScopeContent:View {
 @ObservedObject var store:LabStore
 var body:some View {VStack(alignment:.leading,spacing:12){HistogramView(bins:store.histogram);HStack{Text(store.previewOutput=="sdr" ? "当前帧 · RGB":"当前帧 · SDR 参考 RGB").font(.system(size:10)).foregroundStyle(muted);Spacer();Button("刷新"){store.scopeWindow.refresh()}.disabled(store.isExporting)};Text("拖动标题栏移动 · 主窗口可直接操作").font(.system(size:9)).foregroundStyle(muted)}.padding(16).background(panelColor).preferredColorScheme(.dark).tint(amber)}
}
struct MultiCurveEditor:View {
 @ObservedObject var store:LabStore
 @State var channel=0
 var keys:[WritableKeyPath<Grade,[Double]>]{[\.curve,\.advanced.lumaCurve,\.advanced.redCurve,\.advanced.greenCurve,\.advanced.blueCurve]}
 var body:some View {VStack(spacing:10){Picker("曲线通道",selection:$channel){Text("RGB").tag(0);Text("明度").tag(1);Text("R").tag(2);Text("G").tag(3);Text("B").tag(4)}.pickerStyle(.segmented).labelsHidden();CurveEditor(values:Binding(get:{store.grade[keyPath:keys[channel]]},set:{var g=store.grade;g[keyPath:keys[channel]]=$0;store.change(g)})).frame(height:150);Button("重置当前通道"){var g=store.grade;g[keyPath:keys[channel]]=Grade().curve;store.change(g)}.font(.system(size:10)).buttonStyle(.borderless)}}
}
