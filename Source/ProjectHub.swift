import SwiftUI

struct ProjectHub:View {
 @ObservedObject var store:LabStore
 @State var name=""
 var body:some View {
  VStack(spacing:0){
   HStack(alignment:.top){VStack(alignment:.leading,spacing:5){Text("剪辑工程").font(.system(size:24,weight:.semibold));Text("按工程管理素材，从剪辑软件导入，完成调色后返回。").font(.system(size:12)).foregroundStyle(muted)};Spacer();Button("完成"){store.showProjectHub=false}.buttonStyle(LabButton())}.padding(24)
   Divider().opacity(0.3)
   HStack(spacing:0){
    VStack(alignment:.leading,spacing:14){
     Text("我的工程 · \(store.projects.count)").font(.system(size:12,weight:.semibold)).foregroundStyle(muted)
     ScrollView{VStack(spacing:8){ForEach(store.projects){p in
      Button{store.selectProject(p.id)}label:{HStack(alignment:.top,spacing:10){Image(systemName:p.editing ? "film.stack":"folder").foregroundStyle(amber);VStack(alignment:.leading,spacing:6){Text(p.name).font(.system(size:13,weight:.medium)).lineLimit(2).multilineTextAlignment(.leading);Text("\(p.editing ? "剪辑工程":"素材工程") · \(p.count) 条素材").font(.system(size:10)).foregroundStyle(muted)};Spacer(minLength:0);if p.id==store.currentProjectID{Image(systemName:"checkmark.circle.fill").foregroundStyle(amber)}}.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(p.id==store.currentProjectID ? amber.opacity(0.14):Color.white.opacity(0.035),in:RoundedRectangle(cornerRadius:8))}.buttonStyle(.plain).disabled(store.projectBusy)
     }}}
     Button{store.createMaterialProject()}label:{Label("新建素材工程",systemImage:"plus")}.buttonStyle(LabButton()).disabled(store.projectBusy)
     Button("打开工程文件…"){store.afterProjectHub{store.openProject()}}.buttonStyle(.borderless).font(.system(size:11)).disabled(store.projectBusy)
    }.padding(20).frame(width:265)
    Divider().opacity(0.3)
    VStack(alignment:.leading,spacing:20){
     VStack(alignment:.leading,spacing:9){Text("当前工程").font(.system(size:11,weight:.medium)).foregroundStyle(muted);HStack{TextField("工程名称",text:$name).textFieldStyle(.roundedBorder);Button("重命名"){store.renameCurrentProject(name)}};Text("\(store.interchange == nil ? "独立素材工程":"XML 剪辑工程") · \(store.clips.count) 条素材 · 自动保存").font(.system(size:11)).foregroundStyle(amber)}
     Divider().opacity(0.3)
     VStack(alignment:.leading,spacing:10){Label("导入剪辑",systemImage:"1.circle").font(.system(size:14,weight:.semibold));Text("每个 XML 都新建独立工程，保留当前工程与已有调色。").font(.system(size:12)).foregroundStyle(muted);Button{store.afterProjectHub{store.importEditingXML()}}label:{Label("导入 XML 新建工程…",systemImage:"square.and.arrow.down")}.buttonStyle(LabButton()).disabled(store.projectBusy)}
     VStack(alignment:.leading,spacing:10){Label("完成调色后返回",systemImage:"2.circle").font(.system(size:14,weight:.semibold));Text(store.interchange == nil ? "当前为素材工程，可导出调色视频与 XML，再导入剪辑软件。":"保留原 XML 的剪切结构，替换为当前工程的调色视频。").font(.system(size:12)).foregroundStyle(muted)
      HStack{Button{store.afterProjectHub{store.showExchangeDialog(roundTrip:true)}}label:{Label("返回剪辑软件…",systemImage:"arrow.up.right.square")}.buttonStyle(LabButton(primary:true)).disabled(store.interchange==nil || store.clips.isEmpty || store.projectBusy)
       Button("导出素材与 XML…"){store.afterProjectHub{store.showExchangeDialog(roundTrip:false)}}.buttonStyle(LabButton()).disabled(store.clips.isEmpty || store.projectBusy)}
     }
     Divider().opacity(0.3)
     HStack{Button("继续当前工程任务"){store.afterProjectHub{store.resumeExchange()}}.disabled(store.resumeFolder==nil || store.projectBusy);Button("恢复任务…"){store.afterProjectHub{store.resumeExchange(choose:true)}}.disabled(store.projectBusy)}.font(.system(size:11))
     Text("Final Cut · Premiere · DaVinci Resolve · 剪映\n剪映：主页 → 导入PR或FCP工程 → 剪映_素材排列.fcpxml 或 .xml").font(.system(size:10)).foregroundStyle(muted).lineSpacing(4)
     Spacer(minLength:0)
    }.padding(24).frame(maxWidth:.infinity,alignment:.leading)
   }
  }.frame(width:850,height:600).background(panelColor).preferredColorScheme(.dark)
  .onAppear{name=store.projectName}
  .onChange(of:store.projectName){_,value in name=value}
 }
}

extension FilmLabView {
 var projectSelector:some View {
  Menu{
   ForEach(store.projects){p in Button{store.selectProject(p.id)}label:{if p.id==store.currentProjectID{Label(p.name,systemImage:"checkmark")}else{Text(p.name)}}}
   Divider();Button("新建素材工程"){store.createMaterialProject()};Button("打开工程文件…"){store.openProject()};Button("保存当前工程副本…"){store.saveProject()};Divider();Button("关于与开源许可"){store.showAbout=true}
  }label:{HStack(spacing:7){Image(systemName:store.interchange==nil ? "folder":"film.stack");Text(store.projectName).lineLimit(1).truncationMode(.middle)}}.menuStyle(.borderlessButton).frame(maxWidth:190).disabled(store.projectBusy)
 }
}
