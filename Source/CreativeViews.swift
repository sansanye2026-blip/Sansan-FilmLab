import SwiftUI
import AppKit

struct PointCurvePanel: View {
    @ObservedObject var store: LabStore
    var isDecode = false
    @State private var channel = 0
    @State private var selected: UUID?
    @State private var dragging: UUID?
    @State private var createdPoint = false
    @State private var editing = false

    private var target: WritableKeyPath<Grade,FreeCurves> {
        isDecode ? \.advanced.optics.decode : \.pointCurves
    }
    private var curves: FreeCurves { store.grade[keyPath:target] }
    private var points: [CurvePoint] { curves.channels[channel] }
    private var selectedIndex: Int? { points.firstIndex { $0.id == selected } }
    private var canRemove: Bool {
        if let i = selectedIndex { return i > 0 && i < points.count - 1 }
        return false
    }
    private var tone: Color { channel < 2 ? amber : [Color.red, .green, .blue][channel-2] }

    private func commit(_ values:[CurvePoint]) {
        var g = store.grade
        g[keyPath:target].channels[channel] = values
        store.change(g)
    }
    private func update(_ id: UUID, x:Double, y:Double) {
        var p = points
        guard let i = p.firstIndex(where:{ $0.id == id }) else { return }
        if i > 0 && i < p.count-1 {
            let margin = min(0.001, (p[i+1].x-p[i-1].x) / 3)
            p[i].x = min(p[i+1].x-margin, max(p[i-1].x+margin, x))
        }
        p[i].y = min(1, max(0, y))
        commit(p)
    }

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Toggle(isDecode ? "启用显影前曲线" : "启用任意点曲线", isOn:Binding(
                get:{ curves.enabled }, set:{ value in
                    store.opticalEdit { $0[keyPath:target].enabled = value }
                }))
                .toggleStyle(.switch).controlSize(.mini)
            if curves.enabled {
                Picker("通道",selection:$channel) {
                    ForEach(0..<5,id:\.self){ Text(FreeCurves.names[$0]).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                chart
                if isDecode {
                    HStack {
                        Text("−8 EV")
                        Spacer()
                        Text("中灰")
                        Spacer()
                        Text("+8 EV")
                    }.font(.system(size:10,design:.monospaced)).foregroundStyle(muted)
                }
                if let i = selectedIndex {
                    let p = points[i]
                    coordinate(p, horizontal:true).disabled(!canRemove)
                    coordinate(p, horizontal:false)
                }
                HStack(spacing:8) {
                    Menu("曲线预设") {
                        Button("柔和反差") { preset([0,0.29,0.5,0.71,1]) }
                        Button("增强反差") { preset([0,0.21,0.5,0.79,1]) }
                        Button("抬起暗部") { preset([0.04,0.31,0.52,0.75,1]) }
                        Button("收住高光") { preset([0,0.25,0.49,0.70,0.93]) }
                    }.fixedSize()
                    Spacer(minLength:0)
                    Button("删点") { remove() }.disabled(!canRemove)
                    Button("重置通道") { resetChannel() }
                }.font(.system(size:11)).buttonStyle(.borderless)
                Text("点空白处加点，拖动调整。每通道最多 64 点。")
                    .font(.system(size:10)).foregroundStyle(muted)
                if !isDecode {
                    DisclosureGroup("五点曲线") { MultiCurveEditor(store:store) }
                        .font(.system(size:11))
                }
            } else if !isDecode { MultiCurveEditor(store:store) }
        }
        .font(.system(size:11))
        .onChange(of:channel) { _,_ in clearSelection() }
        .onChange(of:store.active) { _,_ in clearSelection();channel=0 }
    }

    private func coordinate(_ point: CurvePoint, horizontal: Bool) -> some View {
        let key:KeyPath<CurvePoint,Double> = horizontal ? \.x : \.y
        let value = Binding<Double>(get:{
            let current = points.first(where:{ $0.id==point.id }) ?? point
            return isDecode ? 16*current[keyPath:key]-8 : current[keyPath:key]
        },set:{ raw in
            guard let current = points.first(where:{ $0.id==point.id }) else { return }
            let n = isDecode ? (raw+8)/16 : raw
            update(point.id,x:horizontal ? n : current.x,y:horizontal ? current.y : n)
        })
        return LabSlider(title:horizontal ? "输入" : "输出",value:value,
                         range:isDecode ? -8...8 : 0...1, unit:isDecode ? "EV" : "",
                         digits:isDecode ? 2 : 3, resetValue:isDecode ? 16*point.x-8 : point.x)
    }

    private var chart: some View {
        GeometryReader { geometry in
            let values = points
            let spline = FilmCurveSpline(values)
            Canvas { context,size in
                let w = size.width, h = size.height
                for i in 1...3 {
                    let f = CGFloat(i) / 4
                    var path=Path()
                    path.move(to:CGPoint(x:f*w,y:0))
                    path.addLine(to:CGPoint(x:f*w,y:h))
                    path.move(to:CGPoint(x:0,y:f*h))
                    path.addLine(to:CGPoint(x:w,y:f*h))
                    context.stroke(path,with:.color(.white.opacity(i==2 ? 0.15 : 0.08)),lineWidth:1)
                }
                var identity=Path()
                identity.move(to:CGPoint(x:0,y:h))
                identity.addLine(to:CGPoint(x:w,y:0))
                context.stroke(identity,with:.color(.white.opacity(0.28)),style:StrokeStyle(lineWidth:0.8,dash:[3,4]))
                var path=Path()
                for i in 0...256 {
                    let x=Double(i)/256
                    let p=CGPoint(x:x*w,y:(1-spline.at(x))*h)
                    if i==0 { path.move(to:p) } else { path.addLine(to:p) }
                }
                context.stroke(path,with:.color(tone),lineWidth:1.7)
                for point in values {
                    let p=CGPoint(x:point.x*w,y:(1-point.y)*h)
                    let circle=Path(ellipseIn:CGRect(x:p.x-3.5,y:p.y-3.5,width:7,height:7))
                    context.fill(circle,with:.color(point.id==selected ? .white : tone))
                    if point.id==selected {
                        let outer=Path(ellipseIn:CGRect(x:p.x-6.5,y:p.y-6.5,width:13,height:13))
                        context.stroke(outer,with:.color(tone),lineWidth:1)
                    }
                }
            }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0)
                .onChanged { event in drag(event,size:geometry.size) }
                .onEnded { _ in dragging=nil;editing=false;createdPoint=false;store.lastHistory = .distantPast })
        }.frame(height:165).padding(8)
            .background(.black.opacity(0.25),in:RoundedRectangle(cornerRadius:6))
            .overlay { RoundedRectangle(cornerRadius:6).stroke(.white.opacity(0.08)) }
    }

    private func clearSelection() {
        selected=nil
        dragging=nil
        editing=false
        createdPoint=false
    }
    private func drag(_ event:DragGesture.Value,size:CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let x=min(1,max(0,event.location.x/size.width))
        let y=min(1,max(0,1-event.location.y/size.height))
        if !editing {
            editing=true
            store.lastHistory = .distantPast
            func distance(_ point:CurvePoint)->Double {
                hypot((point.x-x)*size.width,(point.y-y)*size.height)
            }
            if let nearest=points.min(by:{ distance($0)<distance($1) }),distance(nearest)<12 {
                dragging=nearest.id
                selected=nearest.id
            } else if points.count<64, x>0.001, x<0.999, !points.contains(where:{ abs($0.x-x)<0.001 }) {
                let point=CurvePoint(x:x,y:y)
                commit((points+[point]).sorted { $0.x<$1.x })
                dragging=point.id
                selected=point.id
                createdPoint=true
            }
            return
        }
        if let id=dragging,createdPoint || hypot(event.translation.width,event.translation.height)>1 {
            update(id,x:x,y:y)
        }
    }
    private func preset(_ samples:[Double]) {
        let next = samples.enumerated().map { CurvePoint(x:Double($0.offset)/Double(samples.count-1),y:$0.element) }
        store.opticalEdit { $0[keyPath:target].channels[channel]=next }
        clearSelection()
    }
    private func remove() {
        guard let i=selectedIndex,canRemove else { return }
        store.opticalEdit { $0[keyPath:target].channels[channel].remove(at:i) }
        clearSelection()
    }
    private func resetChannel() {
        store.opticalEdit { $0[keyPath:target].channels[channel]=FreeCurves().channels[channel] }
        clearSelection()
    }
}

struct CropEditor:View {
 @ObservedObject var store:LabStore
 @Environment(\.dismiss) var dismiss
 @State var draft:FreeCrop
 @State private var origin:FreeCrop?
 @State private var handle="move"
 init(store:LabStore){self.store=store;_draft=State(initialValue:store.grade.crop)}
 func move(_ delta:CGSize,in size:CGSize){
  guard let original=origin else{return}
  let dx=delta.width/size.width,dy=delta.height/size.height
  var c=original
  if handle=="move"{c.x=min(1-c.width,max(0,c.x+dx));c.y=min(1-c.height,max(0,c.y+dy))}
  else{
   var l=c.x,r=c.x+c.width,t=c.y,b=c.y+c.height
   if handle.contains("l"){l=min(r-0.02,max(0,l+dx))};if handle.contains("r"){r=max(l+0.02,min(1,r+dx))}
   if handle.contains("t"){t=min(b-0.02,max(0,t+dy))};if handle.contains("b"){b=max(t+0.02,min(1,b+dy))}
   c.x=l;c.y=t;c.width=r-l;c.height=b-t
  };draft=c
 }
 var body:some View {
  VStack(alignment:.leading,spacing:16){
   HStack{Text("自由裁切").font(.system(size:20,weight:.medium));Spacer();Text("拖动框内移动 · 拖边或角自由改变比例").font(.system(size:11)).foregroundStyle(muted)}
   if let image=store.cropImage {
    GeometryReader{geo in
     let ratio=image.size.width/image.size.height,w=min(geo.size.width,geo.size.height*ratio),h=w/ratio
     ZStack{Image(nsImage:image).resizable().frame(width:w,height:h)
      Canvas{ctx,size in
       let rect=CGRect(x:draft.x*w,y:draft.y*h,width:draft.width*w,height:draft.height*h)
       var shade=Path(CGRect(origin:.zero,size:size));shade.addRect(rect);ctx.fill(shade,with:.color(.black.opacity(0.6)),style:FillStyle(eoFill:true));ctx.stroke(Path(rect),with:.color(amber),lineWidth:2)
       for i in 1...2{var p=Path();p.move(to:CGPoint(x:rect.minX+rect.width*Double(i)/3,y:rect.minY));p.addLine(to:CGPoint(x:rect.minX+rect.width*Double(i)/3,y:rect.maxY));p.move(to:CGPoint(x:rect.minX,y:rect.minY+rect.height*Double(i)/3));p.addLine(to:CGPoint(x:rect.maxX,y:rect.minY+rect.height*Double(i)/3));ctx.stroke(p,with:.color(.white.opacity(0.45)),lineWidth:0.7)}
       for x in [rect.minX,rect.midX,rect.maxX]{for y in [rect.minY,rect.midY,rect.maxY] where !(x==rect.midX && y==rect.midY){ctx.fill(Path(CGRect(x:x-4,y:y-4,width:8,height:8)),with:.color(.white))}}
      }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{v in
       if origin==nil{
        origin=draft;handle="";let p=v.startLocation,r=CGRect(x:draft.x*w,y:draft.y*h,width:draft.width*w,height:draft.height*h)
        if abs(p.x-r.minX)<14{handle+="l"}else if abs(p.x-r.maxX)<14{handle+="r"}
        if abs(p.y-r.minY)<14{handle+="t"}else if abs(p.y-r.maxY)<14{handle+="b"}
        if handle.isEmpty{handle="move"}
       };move(v.translation,in:CGSize(width:w,height:h))
      }.onEnded{_ in origin=nil})
     }.frame(width:w,height:h).frame(maxWidth:.infinity,maxHeight:.infinity)
    }.frame(height:430)
   }else{ProgressView("读取当前帧…").frame(maxWidth:.infinity).frame(height:430)}
   HStack(spacing:12){Button("全画面"){draft.x=0;draft.y=0;draft.width=1;draft.height=1};Text(String(format:"选区 %.1f%% × %.1f%%",draft.width*100,draft.height*100)).font(.system(size:11,design:.monospaced));Spacer();Button("取消"){dismiss()};Button("应用裁切"){var g=store.grade;draft.enabled=true;g.crop=draft;store.lastHistory = .distantPast;store.change(g);dismiss()}.buttonStyle(LabButton(primary:true)).disabled(store.cropImage==nil)}
   Text("只改变画面范围，保留调色。关闭自由裁切可恢复原画幅；取消不会保存本次选区。").font(.system(size:10)).foregroundStyle(muted)
  }.padding(24).frame(width:780).background(panelColor).foregroundStyle(.white).preferredColorScheme(.dark)
 }
}
extension FilmLabView {
 var freeCropPanel:some View {
  VStack(alignment:.leading,spacing:10){
   Toggle("自由裁切输出",isOn:store.boolBinding(\.crop.enabled)).font(.system(size:11))
   Button("在当前帧上调整裁切…"){store.beginCrop()}.buttonStyle(LabButton()).disabled(store.isExporting)
   if store.grade.crop.enabled{
    Text("按选区比例输出；关闭后恢复上方的原画幅设置。").font(.system(size:9)).foregroundStyle(muted)
    cropControl("选区宽度",\.width);cropControl("选区高度",\.height)
    Text(String(format:"位置 %.1f%% / %.1f%%",store.grade.crop.x*100,store.grade.crop.y*100)).font(.system(size:10,design:.monospaced)).foregroundStyle(muted)
   }
   LabSlider(title:"拉直",value:store.binding(\.crop.straighten),range: -45...45,unit:"°",digits:2)
   Text("拉直自动放大填补旋转后的空角，不改变原片。").font(.system(size:9)).foregroundStyle(muted)
  }.padding(10).background(.white.opacity(0.035),in:RoundedRectangle(cornerRadius:6))
 }
 func cropControl(_ title:String,_ key:WritableKeyPath<FreeCrop,Double>)->some View {
  LabSlider(title:title,value:Binding(get:{store.grade.crop[keyPath:key]},set:{var g=store.grade;g.crop[keyPath:key]=$0;g.crop.x=min(g.crop.x,1-g.crop.width);g.crop.y=min(g.crop.y,1-g.crop.height);store.change(g)}),range:0.02...1,digits:3)
 }
}
extension LabStore {
 func beginCrop(){
  guard let clip=activeClip,!isExporting else{return};player.pause();isPlaying=false;cropImage=nil;showCrop=true
  let g=grade,t=currentTime
  Task {do{
   let image=try await Task.detached(priority:.userInitiated){()->NSImage in
    let frame=try FrameReader.read(clip.url,seconds:t);let r=FilmRenderer.shared
    var full=g;full.crop=FreeCrop();full.frameStyle="none"
    let rendered=try r.render(FrameReader.image(frame,grade:full),grade:full,time:frame.seconds,seed:clipSeed(clip.id),maxEdge:960)
    let oriented=CropGeometry.orientAndStraighten(rendered,grade:g)
    let monitored=ColorPipeline.shared.monitor(oriented,grade:g)
    guard let cg=r.context.createCGImage(monitored,from:monitored.extent,format:.RGBA8,colorSpace:r.srgb) else{throw LabError(message:"裁切预览生成失败")};return NSImage(cgImage:cg,size:NSSize(width:cg.width,height:cg.height))
   }.value
   if active==clip.id{cropImage=image}
  }catch{showCrop=false;errorMessage=error.localizedDescription}}
 }
}
