import SwiftUI

let amber = Color(red:0.99,green:0.718,blue:0.35)
let panelColor = Color(red:0.117,green:0.122,blue:0.136)
let canvasColor = Color(red:0.066,green:0.07,blue:0.081)
let muted = Color.white.opacity(0.62)
let hairline = Color.white.opacity(0.085)

struct LabButton:ButtonStyle {
 var primary=false
 @Environment(\.isEnabled) private var enabled
 func makeBody(configuration:Configuration)->some View {
  configuration.label.font(.system(size:12,weight:.medium)).lineLimit(1)
   .padding(.horizontal,12).frame(height:31)
   .foregroundStyle(primary ? Color.black.opacity(0.88):.white.opacity(0.9))
   .background(primary ? amber:.white.opacity(0.07),in:RoundedRectangle(cornerRadius:7))
   .overlay{RoundedRectangle(cornerRadius:7).stroke(primary ? .clear:hairline,lineWidth:1)}
   .opacity(enabled ? (configuration.isPressed ? 0.58:1):0.36)
 }
}
struct StudioIcon:View {
 let icon:String, hint:String
 var active=false
 var action:()->Void
 @State private var hover=false
 init(_ icon:String,_ hint:String,active:Bool=false,action:@escaping ()->Void){
  self.icon=icon;self.hint=hint;self.active=active;self.action=action
 }
 var body:some View {
  Button(action:action){
   Image(systemName:icon).font(.system(size:13,weight:.medium)).frame(width:28,height:27)
    .foregroundStyle(active ? amber:.white.opacity(hover ? 1:0.78))
    .background(active ? amber.opacity(0.115):.white.opacity(hover ? 0.09:0),in:RoundedRectangle(cornerRadius:6))
    .contentShape(Rectangle())
  }.buttonStyle(.plain).help(hint).accessibilityLabel(hint).onHover{hover=$0}
 }
}
struct StudioTabs:View {
 let names:[String]
 @Binding var selection:Int
 var body:some View {
  HStack(spacing:2){
   ForEach(names.indices,id:\.self){i in
    Button{selection=i}label:{
     Text(names[i]).font(.system(size:11.5,weight:.semibold)).lineLimit(1)
      .frame(maxWidth:.infinity).frame(height:26)
      .foregroundStyle(i==selection ? amber:muted)
      .background(i==selection ? Color.white.opacity(0.1):.clear,in:RoundedRectangle(cornerRadius:5))
      .contentShape(Rectangle())
    }.buttonStyle(.plain).accessibilityAddTraits(i==selection ? .isSelected:[])
   }
  }.padding(3).background(.black.opacity(0.23),in:RoundedRectangle(cornerRadius:7))
 }
}
struct PanelGrip:View {
 @Binding var width:Double
 let limits:ClosedRange<Double>
 var right=false
 @State private var start:Double?
 @State private var hover=false
 var body:some View {
  (hover || start != nil ? amber:hairline).frame(width:1)
   .overlay{Color.clear.frame(width:7).contentShape(Rectangle())
    .onHover{isOver in hover=isOver;if isOver{NSCursor.resizeLeftRight.push()}else{NSCursor.pop()}}
    .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged{v in
     let initial=start ?? width;start=initial
     width=min(limits.upperBound,max(limits.lowerBound,initial+v.translation.width*(right ? -1:1)))
    }.onEnded{_ in start=nil})}.zIndex(5)
 }
}
struct StudioSection<Content:View>:View {
 let index:String,title:String
 @State private var expanded:Bool
 let content:()->Content
 init(_ index:String,_ title:String,@ViewBuilder content:@escaping ()->Content){
  self.index=index;self.title=title;self.content=content
  _expanded=State(initialValue:["01","02","02b","03"].contains(index))
 }
 var body:some View {
  VStack(alignment:.leading,spacing:0){
   Button{expanded.toggle()}label:{
    HStack(spacing:8){
     Image(systemName:expanded ? "chevron.down":"chevron.right").font(.system(size:9,weight:.bold)).frame(width:10).foregroundStyle(muted)
     Text(title).font(.system(size:12.5,weight:.semibold))
     Spacer()
     Text(index.uppercased()).font(.system(size:10,design:.monospaced)).foregroundStyle(muted)
    }.padding(.horizontal,13).frame(height:35).contentShape(Rectangle())
   }.buttonStyle(.plain).background(.white.opacity(0.026))
   if expanded{VStack(alignment:.leading,spacing:8){content()}.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,13).padding(.vertical,11)}
   hairline.frame(height:1)
  }
 }
}
struct LabSlider:View {
 let title:String
 @Binding var value:Double
 let range:ClosedRange<Double>
 var unit=""
 var digits=2
 var resetValue:Double?=nil
 @State private var edit=""
 @State private var initial=""
 @FocusState private var focused:Bool
 @Environment(\.isEnabled) private var enabled
 private var home:Double {
  if let resetValue{return resetValue}
  switch title {
  case "印相后色温","色温":return 6500
  case "显影反差","对比度","饱和度","混合强度","高光光晕","乳剂散射","层间作用":return 1
  case "水平位置","垂直位置":return 0.5
  case "羽化":return 0.6
  case "半径":return 0.4
  case "胶片颗粒":return 0.35
  default:return max(0,range.lowerBound)
  }
 }
 private func fraction(_ v:Double)->Double{min(1,max(0,(v-range.lowerBound)/max(0.000001,range.upperBound-range.lowerBound)))}
 private var colors:[Color] {
  if title.contains("色温"){return [.blue,.white.opacity(0.65),.orange]}
  if title.contains("色调"){return [.green,.pink]}
  if title.contains("饱和度"){return [.red,.yellow,.green,.cyan,.blue,.purple,.pink]}
  if title.contains("黄色"){return [.blue,.yellow]}
  if title.contains("品红"){return [.green,.pink]}
  return []
 }
 private var text:String{String(format:"%.*f",digits,value)}
 private func assign(_ v:Double){
  guard enabled,v.isFinite else{return}
  let safe=min(range.upperBound,max(range.lowerBound,digits==0 ? v.rounded():v))
  if safe != value{value=safe}
 }
 private func submit(){
  guard edit != initial, text==initial else{return}
  if let v=Double(edit.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:",",with:".")){assign(v)}
  edit=text
 }
 var body:some View {
  HStack(spacing:8){
   Text(title).font(.system(size:11)).lineLimit(1).minimumScaleFactor(0.82).foregroundStyle(.white.opacity(0.8))
    .frame(width:76,alignment:.leading).contentShape(Rectangle()).onTapGesture(count:2){assign(home)}.help("\(title) · 双击复位")
   GeometryReader{geo in
    let w=max(1,geo.size.width-10)
    let x=w*fraction(value),z=w*fraction(home)
    ZStack(alignment:.leading){
     Capsule().fill(.white.opacity(0.16)).frame(height:3)
     if colors.isEmpty{Capsule().fill(amber.opacity(0.85)).frame(width:abs(x-z),height:3).offset(x:min(x,z))}
     else{Capsule().fill(LinearGradient(colors:colors,startPoint:.leading,endPoint:.trailing)).frame(height:3).opacity(0.8)}
     Rectangle().fill(.white.opacity(0.42)).frame(width:1,height:7).offset(x:z)
     Circle().fill(Color(white:0.92)).frame(width:10,height:10).shadow(color:.black.opacity(0.42),radius:1,y:1).offset(x:x-5)
    }.frame(width:w,height:geo.size.height,alignment:.leading).padding(.horizontal,5)
    .contentShape(Rectangle())
    .gesture(DragGesture(minimumDistance:0).onChanged{v in
     let f=min(1,max(0,(v.location.x-5)/w))
     let raw=range.lowerBound+f*(range.upperBound-range.lowerBound)
     assign(digits==0 ? raw.rounded():raw)
    })
   }.frame(minWidth:38).accessibilityElement().accessibilityLabel(title).accessibilityValue(text+unit)
    .accessibilityAdjustableAction{direction in assign(value+(direction == .increment ? 1 : -1)*pow(10,Double(-digits)))}
   HStack(spacing:2){
    TextField("",text:Binding(get:{focused ? edit:text},set:{edit=$0}))
     .focused($focused).textFieldStyle(.plain).multilineTextAlignment(.trailing).font(.system(size:10.5,design:.monospaced))
     .onChange(of:focused){_,isOn in if isOn{initial=text;edit=text}else{submit()}}
     .onSubmit{focused=false}.onExitCommand{edit=text;focused=false}
    if !unit.isEmpty{Text(unit).font(.system(size:8)).foregroundStyle(muted)}
   }.padding(.horizontal,5).frame(width:65,height:21).background(.black.opacity(0.24),in:RoundedRectangle(cornerRadius:4))
    .overlay{RoundedRectangle(cornerRadius:4).stroke(focused ? amber:hairline)}
  }.frame(height:22).opacity(enabled ? 1:0.5)
 }
}

