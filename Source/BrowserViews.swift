import SwiftUI

extension FilmLabView {
 var filteredClips:[Clip]{
  store.clips.filter{c in
   (clipQuery.isEmpty || c.name.localizedCaseInsensitiveContains(clipQuery)) &&
   (clipFilter==0 || (clipFilter == -1 && store.selected.contains(c.id)) || (clipFilter == -2 && c.offline) || (clipFilter>0 && (c.rating ?? 0)>=clipFilter))
  }
 }
 var clipBrowser:some View {
  VStack(spacing:0){
   HStack{
    Button{grid=false}label:{Label("返回调色",systemImage:"chevron.left")}.buttonStyle(LabButton())
    StudioSearch(placeholder:"搜索视频",query:$clipQuery)
    Menu{
     Button("全部视频"){clipFilter=0};Button("只看已勾选"){clipFilter = -1};Button("离线素材"){clipFilter = -2}
     Divider()
     ForEach(1...5,id:\.self){i in Button("至少 \(i) 星"){clipFilter=i}}
    }label:{Text(clipFilter==0 ? "全部":(clipFilter == -1 ? "已勾选":(clipFilter == -2 ? "离线":"\(clipFilter) 星以上")))}.fixedSize().menuStyle(.borderlessButton)
    Slider(value:$thumbSize,in:135...275).frame(width:75).controlSize(.mini).help("缩略图尺寸")
   }.padding(12)
   selectionBar(filteredClips)
   Divider()
   if filteredClips.isEmpty {
    Text("没有符合条件的素材").foregroundStyle(muted).frame(maxHeight:.infinity)
   }else{
    ScrollView{
     LazyVGrid(columns:[GridItem(.adaptive(minimum:thumbSize),spacing:12)],spacing:16){
      ForEach(filteredClips){c in card(c,large:true)}
     }.padding(14)
    }
   }
  }.disabled(store.projectBusy)
 }
 var filmstrip:some View {
  VStack(spacing:0){
   selectionBar(store.clips)
   if stripOpen{
    ScrollViewReader{proxy in
     ScrollView(.horizontal){
      LazyHStack(spacing:9){
       ForEach(store.clips){c in card(c,large:false).frame(width:135).id(c.id)}
      }.padding(.horizontal,13)
     }.scrollIndicators(.hidden).frame(height:100).padding(.bottom,10)
      .onAppear{if let id=store.active{proxy.scrollTo(id,anchor:.center)}}
      .onChange(of:store.active){_,id in if let id{proxy.scrollTo(id,anchor:.center)}}
    }
   }
  }.background(panelColor.opacity(0.7)).disabled(store.projectBusy)
 }
 func selectionBar(_ clips:[Clip])->some View{
  HStack(spacing:6){
   if !grid{
    StudioIcon(stripOpen ? "chevron.down":"chevron.up","收起或展开素材预览"){stripOpen.toggle()}
   }
   Text("素材 \(clips.count)").fontWeight(.medium)
   if !store.selected.isEmpty{Text("已选 \(store.selected.count)").foregroundStyle(amber)}
   Spacer(minLength:0)
   Button(grid ? "选中筛选结果":"全选"){store.selected=Set(clips.map(\.id))}
   Button("清空勾选"){store.selected=[]}.disabled(store.selected.isEmpty)
   if !store.lastSync.isEmpty{Button("撤回同步"){store.revertSync()}}
   Button("同步…"){confirmSync=true}.foregroundStyle(amber).disabled(!ready || store.syncTargets.isEmpty)
   if store.interchange==nil{
    StudioIcon("trash","从工程移除勾选项，保留原文件"){confirmRemove=true}.disabled(store.selected.isEmpty)
   }
  }.lineLimit(1).buttonStyle(.plain).font(.system(size:11)).padding(.horizontal,12).frame(height:36)
 }
 func card(_ clip:Clip,large:Bool)->some View{
  ClipThumbnail(clip:clip,thumb:store.thumbnails[clip.id],selected:store.selected.contains(clip.id),active:store.active==clip.id,large:large,
   open:{
    if clip.id != store.active{store.activate(clip.id)}
    grid=false
   },check:{store.toggleSelected(clip.id)},rate:{store.rate(clip,$0)},relink:{store.relink(clip)})
 }
}

struct ClipThumbnail:View {
 let clip:Clip,thumb:NSImage?,selected:Bool,active:Bool,large:Bool
 let open:()->Void,check:()->Void,rate:(Int)->Void,relink:()->Void
 var body:some View {
  VStack(alignment:.leading,spacing:5){
   ZStack(alignment:.topLeading){
    Button(action:open){
     Color.black.aspectRatio(16/9,contentMode:.fit)
      .overlay{GeometryReader{geo in
       if let thumb{
        Image(nsImage:thumb).resizable().scaledToFill().frame(width:geo.size.width,height:geo.size.height).clipped()
       }else{Image(systemName:clip.offline ? "link.badge.plus":"film").foregroundStyle(muted).frame(maxWidth:.infinity,maxHeight:.infinity)}
      }}
      .overlay(alignment:.bottomTrailing){
       Text(clip.offline ? "离线":timeLabel(clip.duration)).font(.system(size:9,weight:.medium,design:.monospaced))
        .foregroundStyle(clip.offline ? amber:.white).padding(3).background(.black.opacity(0.68),in:RoundedRectangle(cornerRadius:3)).padding(5)
      }
      .overlay(alignment:.bottomLeading){
       if let n=clip.rating,n>0{Text("\(n) ★").font(.system(size:9)).foregroundStyle(amber).padding(3).background(.black.opacity(0.75),in:RoundedRectangle(cornerRadius:3)).padding(5)}
      }
      .clipShape(RoundedRectangle(cornerRadius:5))
      .overlay{RoundedRectangle(cornerRadius:5).strokeBorder(active ? amber:hairline,lineWidth:active ? 2:1)}
    }.buttonStyle(.plain).help("打开调色 · \(clip.name)")
    Button(action:check){
     Image(systemName:selected ? "checkmark.square.fill":"square").font(.system(size:14))
      .foregroundStyle(selected ? amber:.white).frame(width:22,height:22).background(.black.opacity(0.58),in:RoundedRectangle(cornerRadius:4))
    }.buttonStyle(.plain).padding(4).help(selected ? "取消批处理勾选":"勾选用于批处理")
   }
   Text(clip.name).font(.system(size:large ? 11:10,weight:.medium)).lineLimit(1).truncationMode(.middle)
    .foregroundStyle(active ? amber:.white.opacity(0.8)).onTapGesture(perform:open)
   if large{
    HStack(spacing:3){
     ForEach(1...5,id:\.self){i in
      Button{rate(i==clip.rating ? 0:i)}label:{Image(systemName:i <= (clip.rating ?? 0) ? "star.fill":"star").foregroundStyle(i <= (clip.rating ?? 0) ? amber:muted)}
     }
     Spacer()
     if clip.offline{Button("重新链接",action:relink).foregroundStyle(amber)}
     else{Text(clip.status).foregroundStyle(muted)}
    }.font(.system(size:10)).buttonStyle(.plain)
   }
  }.contextMenu{
   Button("打开调色",action:open);Button(selected ? "取消勾选":"勾选素材",action:check)
   Menu("星级"){Button("清除星级"){rate(0)};ForEach(1...5,id:\.self){n in Button("\(n) 星"){rate(n)}}}
   Divider()
   if clip.offline{Button("重新链接视频…",action:relink)}
   else{Button("在访达中显示"){NSWorkspace.shared.activateFileViewerSelecting([clip.url])}}
  }
 }
}

