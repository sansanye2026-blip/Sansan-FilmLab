import SwiftUI

extension FilmLabView {
 var library:some View {
  VStack(spacing:0){
   HStack{
    Text("暗房材料").font(.system(size:13,weight:.semibold))
    Spacer()
    if store.buildingThumbs{ProgressView().controlSize(.mini)}
    StudioIcon("arrow.clockwise","以当前帧刷新材料预览"){store.prepareFilmThumbnails()}.disabled(store.active==nil)
   }.padding(.horizontal,13).frame(height:42)
   StudioTabs(names:["胶片","相纸","画幅边框"],selection:$materialTab).padding(.horizontal,11).padding(.bottom,10)
   if materialTab==2{
    ScrollView{VStack(alignment:.leading,spacing:11){advancedFramePanel}.padding(12)}.disabled(!ready)
   }else{
    StockShelf(store:store,paper:materialTab==1,isBrowsing:grid).id(materialTab)
   }
  }.frame(maxHeight:.infinity,alignment:.top).background(panelColor)
   .onAppear{store.setStockPreviewShelf(isPaper:materialTab==1)}
   .onChange(of:materialTab){_,tab in store.setStockPreviewShelf(isPaper:tab==1)}
 }
}
struct StudioSearch:View {
 let placeholder:String
 @Binding var query:String
 var body:some View {
  HStack(spacing:6){Image(systemName:"magnifyingglass").foregroundStyle(muted)
   TextField(placeholder,text:$query).textFieldStyle(.plain).onExitCommand{query=""}
   if !query.isEmpty{Button{query=""}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(muted)}.buttonStyle(.plain)}
  }.font(.system(size:11.5)).padding(.horizontal,9).frame(height:28)
   .background(.black.opacity(0.22),in:RoundedRectangle(cornerRadius:6))
   .overlay{RoundedRectangle(cornerRadius:6).stroke(hairline)}
 }
}
struct StockShelf:View {
 @ObservedObject var store:LabStore
 let paper:Bool
 let isBrowsing:Bool
 @State private var query=""
 @State private var category=0
 @State private var favoritesOnly=false
 @AppStorage("studio.stockStars") private var stars=""
 var favorites:Set<String>{Set(stars.split(separator:"|").map(String.init))}
 var selected:String{paper ? store.grade.paper:store.grade.film}
 var current:FilmStock?{store.renderer.stocks.first{$0.id==selected}}
 let categories=["全部胶片","彩色负片","反转片","黑白胶片","光谱资料","拟合与同源"]
 var visible:[FilmStock] {
  let favoriteIDs=favorites,q=query.trimmingCharacters(in:.whitespacesAndNewlines)
  return store.renderer.stocks.filter{f in
   guard f.isPrint==paper,(!favoritesOnly || favoriteIDs.contains(f.id)),
    q.isEmpty || f.name.localizedCaseInsensitiveContains(q) || f.id.localizedCaseInsensitiveContains(q) else{return false}
   switch category{
    case 1:return !f.positive && !f.monochrome
    case 2:return f.positive
    case 3:return f.monochrome
    case 4:return f.profileOrigin=="spektrafilm"
    case 5:return f.profileOrigin != "spektrafilm"
    default:return true
   }
  }
 }
 var body:some View {
  let stocks=visible
  return ScrollViewReader{proxy in
   VStack(spacing:8){
    StudioSearch(placeholder:paper ? "搜索印相材料":"搜索品牌、型号或感光度",query:$query)
    if paper{paperOptions.disabled(isBrowsing)}
    HStack(spacing:5){
     if !paper{
      Menu{ForEach(categories.indices,id:\.self){i in Button(categories[i]){category=i}}}label:{Text(categories[category])}.menuStyle(.borderlessButton).fixedSize()
     }else{Text("相纸与拷贝片")}
     Text("\(stocks.count)").monospacedDigit().foregroundStyle(muted)
     Spacer(minLength:2)
     StudioIcon(favoritesOnly ? "star.fill":"star","仅看收藏",active:favoritesOnly){favoritesOnly.toggle()}
     StudioIcon("scope","定位当前材料"){
      query="";favoritesOnly=false;category=0
      DispatchQueue.main.async{proxy.scrollTo(selected,anchor:.center)}
     }
    }.font(.system(size:11.5))
    ScrollView{
     if stocks.isEmpty{
      VStack(spacing:13){Text(favoritesOnly ? "此分类暂无收藏":"没有匹配的材料").foregroundStyle(muted)
       Button("显示全部"){query="";favoritesOnly=false;category=0}
      }.font(.system(size:12)).padding(.top,35)
     }
     LazyVGrid(columns:[GridItem(.adaptive(minimum:102,maximum:180),spacing:8)],spacing:10){
      ForEach(stocks){f in
       let compatible = !paper || (store.filmStock?.positive != true && store.filmStock?.monochrome==f.monochrome)
       StockTile(stock:f,image:paper ? store.paperThumbs[f.id]:store.filmThumbs[f.id],
        active:selected==f.id && store.grade.filmEnabled && (!paper || store.grade.advanced.printMode != "scan"),
        favorite:favorites.contains(f.id),compatible:compatible,
        canApply:store.activeClip?.offline==false && !store.projectBusy && !isBrowsing,
        apply:{pick(f)},star:{
         var ids=favorites
         if ids.contains(f.id){ids.remove(f.id)}else{ids.insert(f.id)}
         stars=ids.sorted().joined(separator:"|")
        })
        .id(f.id)
        .onAppear{store.prioritizeStockPreview(f.id)}
        .onDisappear{store.deprioritizeStockPreview(f.id)}
      }
     }.padding(.horizontal,2).padding(.top,2).padding(.bottom,10)
    }.scrollIndicators(.hidden)
    .onChange(of:category){_,_ in if let first=stocks.first{proxy.scrollTo(first.id,anchor:.top)}}
    if let active=current {
     VStack(alignment:.leading,spacing:4){
      Text(active.name).font(.system(size:11,weight:.medium)).foregroundStyle(amber).lineLimit(1).truncationMode(.middle)
      Text(active.detail).font(.system(size:10)).lineLimit(2).foregroundStyle(muted)
     }.frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,12)
    }
   }.padding(.horizontal,11)
  }
 }
 var paperOptions:some View {
  VStack(alignment:.leading,spacing:7){
   Picker("路径",selection:store.textBinding(\.advanced.printMode)){
    Text("胶片印相").tag("paper");Text("直接扫描").tag("scan");Text("数字中间片").tag("digital")
   }
   Toggle("扩展材料动态范围",isOn:store.boolBinding(\.advanced.extendedRange))
   Toggle("换胶片时配对推荐相纸",isOn:$store.pairPaper)
   if store.filmStock?.positive==true{Text("反转片直接扫描，无需相纸。").foregroundStyle(amber)}
   else{Text("仅可选同类相纸。单击可从扫描切回印相。").foregroundStyle(muted)}
  }.font(.system(size:11)).controlSize(.small).disabled(store.projectBusy || store.activeClip?.offline != false)
 }
 func pick(_ stock:FilmStock){
  if !paper{store.pickFilm(stock.id);return}
  var g=store.grade;g.paper=stock.id;g.filmEnabled=true
  if g.advanced.printMode=="scan"{g.advanced.printMode="paper"}
  store.lastHistory = .distantPast;store.bypass=false;store.change(g);store.schedulePreview()
 }
}
extension FilmStock {
 var detail:String {
  let type=isPrint ? (monochrome ? "黑白印相":"彩色印相"):(monochrome ? "黑白胶片":(positive ? "反转片":"彩色负片"))
  if let source=derivedFrom{return "\(type) · 同源于 \(source.replacingOccurrences(of:"_",with:" "))"}
  return type + (profileOrigin=="datasheet" ? " · 厂商资料拟合":" · spektrafilm")
 }
}
struct StockTile:View {
 let stock:FilmStock,image:NSImage?
 let active:Bool,favorite:Bool,compatible:Bool,canApply:Bool
 let apply:()->Void,star:()->Void
 @State private var hover=false
 var body:some View {
  ZStack(alignment:.topTrailing){
   Button(action:apply){
    ZStack(alignment:.bottomLeading){
     Color(white:0.16).aspectRatio(1.24,contentMode:.fit)
      .overlay{GeometryReader{geo in
       if let image{Image(nsImage:image).resizable().scaledToFill().frame(width:geo.size.width,height:geo.size.height).clipped()}
       else{Image(systemName:compatible ? "camera.filters":"lock").foregroundStyle(muted).frame(maxWidth:.infinity,maxHeight:.infinity)}
      }}
     LinearGradient(colors:[.clear,.black.opacity(0.18),.black.opacity(0.86)],startPoint:.top,endPoint:.bottom)
     Text(stock.name).font(.system(size:11,weight:.semibold)).foregroundStyle(.white)
      .lineLimit(3).minimumScaleFactor(0.84).multilineTextAlignment(.leading).padding(7)
    }.clipShape(RoundedRectangle(cornerRadius:6))
     .overlay{RoundedRectangle(cornerRadius:6).strokeBorder(active ? amber:.white.opacity(hover ? 0.5:0.07),lineWidth:active ? 2:1)}
     .overlay(alignment:.topLeading){
      if active{Image(systemName:"checkmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.black,amber).padding(6)}
      else if stock.derivedFrom != nil{Text("同源").font(.system(size:9)).padding(3).background(.black.opacity(0.68),in:RoundedRectangle(cornerRadius:3)).padding(5)}
     }
   }.buttonStyle(.plain).disabled(!compatible || !canApply)
   if hover || favorite{
    Button(action:star){Image(systemName:favorite ? "star.fill":"star").font(.system(size:11)).foregroundStyle(favorite ? amber:.white)
     .frame(width:22,height:22).background(.black.opacity(0.6),in:Circle())}.buttonStyle(.plain).padding(4).help(favorite ? "取消收藏":"收藏")
   }
  }.onHover{hover=$0}.help("\(stock.name)\n\(stock.detail)\n" + (compatible ? "单击应用到当前视频":"与当前胶片不兼容"))
 }
}

