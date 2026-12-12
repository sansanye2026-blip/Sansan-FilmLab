import SwiftUI
import AVFoundation

extension FilmLabView {
 var ready:Bool{store.activeClip?.offline==false && !store.projectBusy}
 var center:some View{
  VStack(spacing:0){
   if grid && !store.clips.isEmpty{clipBrowser}
   else{
    viewerBar
    ZStack{
     if let clip=store.activeClip {
      if clip.offline {
       VStack(spacing:15){
        Image(systemName:"externaldrive.badge.exclamationmark").font(.largeTitle).foregroundStyle(amber)
        Text("素材离线").font(.title3)
        Text(clip.path).font(.caption).foregroundStyle(muted).lineLimit(3).truncationMode(.middle).textSelection(.enabled)
        Button("重新链接视频…"){store.relink(clip)}.buttonStyle(LabButton(primary:true)).disabled(store.projectBusy)
       }.padding(30)
      }else{screen}
     }else{welcome}
    }.frame(maxWidth:.infinity,maxHeight:.infinity).background(canvasColor)
    if store.active != nil{
     transport.disabled(!ready)
     if !focusMode {
      hairline.frame(height:1)
      filmstrip
     }
    }
   }
  }.background(Color(white:0.086))
   .onChange(of:store.active){_,_ in pan = .zero;dragOrigin = .zero}
 }
 var viewerBar:some View{
  HStack(spacing:3){
   if !store.clips.isEmpty{
    StudioIcon("square.grid.2x2","观片 · 浏览工程全部视频"){store.player.pause();store.isPlaying=false;grid=true;focusMode=false}
    Text(store.activeClip?.name ?? "").lineLimit(1).truncationMode(.middle).help(store.activeClip?.path ?? "")
     .font(.system(size:12,weight:.medium)).padding(.leading,3)
   }
   Spacer(minLength:2)
   if store.active != nil{
    Menu{ForEach([1.0,1.5,2,3,4],id:\.self){z in Button(z==1 ? "适合画布":"放大 \(Int(z*100))%"){store.zoom=z;pan = .zero;dragOrigin = .zero;if z>1 && store.compare{store.compare=false;store.schedulePreview()}}}}label:{Text(store.zoom==1 ? "适合":"\(Int(store.zoom*100))%")}.menuStyle(.borderlessButton).fixedSize().font(.system(size:11))
    StudioIcon("crop","在当前帧上自由裁切",active:store.grade.crop.enabled){store.beginCrop()}.disabled(!ready)
    StudioIcon("grid","三分线，仅用于预览",active:guides){guides.toggle()}
    StudioIcon("rectangle.split.2x1","左右划分对比 · 拖动画面移动分界",active:store.compare){
     store.compare.toggle();store.zoom=1;pan = .zero;dragOrigin = .zero;store.bypass=false;store.schedulePreview()
    }.disabled(!ready)
    Button{store.bypass.toggle();store.compare=false;store.schedulePreview()}label:{
     Label(store.bypass ? "原片":"调色后",systemImage:"circle.lefthalf.filled").font(.system(size:11,weight:.medium))
      .frame(width:72,height:26).background(.white.opacity(0.075),in:RoundedRectangle(cornerRadius:6))
      .foregroundStyle(store.bypass ? amber:.white.opacity(0.87))
    }.buttonStyle(.plain).disabled(!ready)
   }
   StudioIcon(focusMode ? "arrow.down.right.and.arrow.up.left":"arrow.up.left.and.arrow.down.right","专注预览  ⌘↩",active:focusMode){focusMode.toggle()}
  }.padding(.horizontal,11).frame(height:42)
 }
 var screen:some View {
  GeometryReader{geo in
   let s=store.outputSize
   let ratio=max(1,s.width)/max(1,s.height)
   let w=max(2,min(geo.size.width-30,(geo.size.height-45)*ratio)),h=w/ratio
   VStack(spacing:8){
    PlayerSurface(store:store)
     .frame(width:w,height:h).scaleEffect(store.zoom)
     .offset(limitedPan(pan,w,h)).frame(width:w,height:h).clipped()
     .overlay{
      if guides{
       Canvas{ctx,size in
        var p=Path()
        for n in [1.0/3,2.0/3]{
         p.move(to:CGPoint(x:n*size.width,y:0));p.addLine(to:CGPoint(x:n*size.width,y:size.height))
         p.move(to:CGPoint(x:0,y:n*size.height));p.addLine(to:CGPoint(x:size.width,y:n*size.height))
        }
        ctx.stroke(p,with:.color(.white.opacity(0.68)),lineWidth:0.7)
       }.allowsHitTesting(false)
      }
      if store.compare{
       ZStack(alignment:.topLeading){
        Color.clear
        Rectangle().fill(.white).frame(width:1.5).offset(x:w*store.comparePosition)
        HStack{Text("原片");Spacer();Text("调色后")}.font(.system(size:10)).padding(6).background(.black.opacity(0.5))
        Image(systemName:"arrow.left.and.right").font(.system(size:11)).padding(6).background(.black.opacity(0.68),in:Circle()).position(x:w*store.comparePosition,y:h*0.5)
       }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{v in store.comparePosition=min(0.98,max(0.02,v.location.x/w));store.schedulePreview()})
      }else if store.zoom>1{
       Color.clear.contentShape(Rectangle()).gesture(DragGesture().onChanged{v in
        pan=limitedPan(CGSize(width:dragOrigin.width+v.translation.width,height:dragOrigin.height+v.translation.height),w,h)
       }.onEnded{_ in dragOrigin=pan})
      }
     }
     .overlay{Rectangle().stroke(.white.opacity(0.46),lineWidth:1).allowsHitTesting(false)}
     .shadow(color:.black.opacity(0.42),radius:8,y:3)
    HStack(spacing:10){
     Text("\(Int(s.width)) × \(Int(s.height))")
     Text(String(format:"%.2f fps",store.activeClip?.fps ?? 0))
     Text(store.grade.crop.enabled ? "自由裁切":(store.grade.aspect=="source" ? "原画幅":store.grade.aspect))
     Text(FrameLayout.styles.first{$0.0==store.grade.frameStyle}?.1 ?? "")
     Text(store.grade.outputSpace.uppercased()).foregroundStyle(amber)
    }.lineLimit(1).font(.system(size:10,design:.monospaced)).foregroundStyle(muted)
   }.frame(width:geo.size.width,height:geo.size.height)
  }
 }
 func limitedPan(_ offset:CGSize,_ w:Double,_ h:Double)->CGSize{
  let dx=(store.zoom-1)*w/2,dy=(store.zoom-1)*h/2
  return CGSize(width:max(-dx,min(dx,offset.width)),height:max(-dy,min(dy,offset.height)))
 }
 var welcome:some View {
  VStack(spacing:16){
   Image(systemName:"film.stack").font(.system(size:37,weight:.light)).foregroundStyle(amber)
   Text("视频暗房").font(.system(size:22,weight:.medium))
   Text("拖入视频，或从剪辑工程开始").font(.system(size:13)).foregroundStyle(muted)
   HStack{
    Button{store.importPanel()}label:{Label("导入视频",systemImage:"plus")}.buttonStyle(LabButton(primary:true)).disabled(store.interchange != nil)
    Button("导入 XML…"){store.importEditingXML()}.buttonStyle(LabButton())
   }
   Button("试用内置样片"){if let u=Bundle.main.url(forResource:"Demo",withExtension:"mp4"){store.importURLs([u])}}.buttonStyle(.borderless).font(.system(size:11))
  }.disabled(store.projectBusy)
 }
 var transport:some View{
  VStack(spacing:3){
   TransportPlayhead(store:store,playhead:store.clock)
   HStack(spacing:10){
    Menu{
     Button("自动 · 播放 480，暂停 960 px"){store.changePrecision(0)}
     Divider()
     ForEach([480.0,720,960,1280,1920],id:\.self){v in
     Button("\(Int(v)) px"){store.changePrecision(v)}
    }}label:{Label((store.precision==0 ? "自动 ":"") + "\(Int(store.previewEdge)) px",systemImage:"display")}.fixedSize().help("实时预览长边，不影响导出")
    hdrMonitorMenu
    Spacer(minLength:2)
    StudioIcon("camera","保存当前帧"){store.snapshot()}
    Button{store.scopeWindow.toggle(store)}label:{
     Label("直方图",systemImage:"waveform.path").foregroundStyle(store.scopeVisible ? amber:muted)
    }.buttonStyle(.plain).fixedSize()
   }.font(.system(size:11)).menuStyle(.borderlessButton)
  }.padding(.horizontal,16).padding(.vertical,7)
 }
}


// The time observer only invalidates transport controls, even in a large project.
struct TransportPlayhead:View {
 @ObservedObject var store:LabStore
 @ObservedObject var playhead:PlaybackClock
 func clock(_ time:Double)->String{
  let ms=Int((time.isFinite ? max(time,0):0)*1000)
  return String(format:"%02d:%02d:%02d.%03d",ms/3600000,ms/60000%60,ms/1000%60,ms%1000)
 }
 var body:some View{
  VStack(spacing:3){
   Slider(value:Binding(get:{playhead.seconds},set:{store.seek($0)}),in:0...max(0.01,store.activeClip?.duration ?? 1)).controlSize(.mini)
   HStack{
    Text(clock(playhead.seconds)).foregroundStyle(.white.opacity(0.9))
    Spacer()
    StudioIcon("backward.frame","上一帧"){store.step(-1)}
    Button{store.togglePlayback()}label:{Image(systemName:store.isPlaying ? "pause.fill":"play.fill").font(.system(size:17)).frame(width:28,height:28)}.buttonStyle(.plain).keyboardShortcut(.space,modifiers:[]).help("播放或暂停  空格")
    StudioIcon("forward.frame","下一帧"){store.step(1)}
    Spacer()
    Text(clock(store.activeClip?.duration ?? 0)).foregroundStyle(muted)
   }.font(.system(size:10.5,design:.monospaced))
  }
 }
}
