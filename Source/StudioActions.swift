import SwiftUI

enum GradeGroup:String, CaseIterable, Identifiable {
 case stock="胶片、相纸与光学效果", light="显影前曝光与白平衡", color="精细校色、曲线与细节", local="局部蒙版与 LUT", frame="边框、日期与构图", output="输出色彩空间"
 var id:Self {self}
 static let defaults:Set<Self>=[.stock,.light,.color,.local]
}
extension Grade {
 func applying(_ groups:Set<GradeGroup>,to previous:Grade)->Grade {
  // Start with the selected darkroom recipe, then preserve independent groups.
  var g=groups.contains(.stock) ? self:previous
  g.inputProfile=previous.inputProfile;g.codeRange=previous.codeRange
  let l=groups.contains(.light) ? self:previous
  g.temperature=l.temperature;g.tint=l.tint;g.filmExposure=l.filmExposure
  let c=groups.contains(.color) ? self:previous
  g.exposure=c.exposure;g.contrast=c.contrast;g.saturation=c.saturation;g.vibrance=c.vibrance
  g.highlights=c.highlights;g.shadows=c.shadows;g.black=c.black;g.white=c.white
  g.liftR=c.liftR;g.liftG=c.liftG;g.liftB=c.liftB
  g.midR=c.midR;g.midG=c.midG;g.midB=c.midB
  g.gainR=c.gainR;g.gainG=c.gainG;g.gainB=c.gainB
  g.sharpness=c.sharpness;g.denoise=c.denoise;g.vignette=c.vignette
  g.hue=c.hue;g.lum=c.lum;g.sat=c.sat;g.curve=c.curve;g.pointCurves=c.pointCurves
  g.advanced.postTemperature=c.advanced.postTemperature;g.advanced.postTint=c.advanced.postTint
  g.advanced.brightness=c.advanced.brightness;g.advanced.masterR=c.advanced.masterR
  g.advanced.masterG=c.advanced.masterG;g.advanced.masterB=c.advanced.masterB
  g.advanced.redCurve=c.advanced.redCurve;g.advanced.greenCurve=c.advanced.greenCurve
  g.advanced.blueCurve=c.advanced.blueCurve;g.advanced.lumaCurve=c.advanced.lumaCurve
  let m=groups.contains(.local) ? self:previous
  g.maskEnabled=m.maskEnabled;g.maskX=m.maskX;g.maskY=m.maskY;g.maskRadius=m.maskRadius
  g.maskFeather=m.maskFeather;g.maskExposure=m.maskExposure;g.maskInvert=m.maskInvert
  g.lutName=m.lutName;g.lutSize=m.lutSize;g.lutData=m.lutData;g.lutMix=m.lutMix
  let f=groups.contains(.frame) ? self:previous,a=f.advanced
  g.crop=f.crop;g.frameStyle=f.frameStyle;g.aspect=f.aspect;g.frameWidth=f.frameWidth;g.fillFrame=f.fillFrame
  g.advanced.flipH=a.flipH;g.advanced.flipV=a.flipV;g.advanced.quarterTurns=a.quarterTurns
  g.advanced.cropX=a.cropX;g.advanced.cropY=a.cropY
  g.advanced.edgeFormat=a.edgeFormat;g.advanced.edgeMode=a.edgeMode;g.advanced.edgeGate=a.edgeGate
  g.advanced.edgeHoles=a.edgeHoles;g.advanced.edgeText=a.edgeText;g.advanced.edgeFog=a.edgeFog
  g.advanced.edgeLeaks=a.edgeLeaks;g.advanced.edgeSeed=a.edgeSeed;g.advanced.frameNumber=a.frameNumber
  g.advanced.dateOn=a.dateOn;g.advanced.dateText=a.dateText;g.advanced.dateStyle=a.dateStyle
  g.advanced.datePlacement=a.datePlacement;g.advanced.dateCorner=a.dateCorner
  g.advanced.dateSize=a.dateSize;g.advanced.dateEV=a.dateEV
  let o=groups.contains(.output) ? self:previous
  g.outputSpace=o.outputSpace;g.hdrPeak=o.hdrPeak
  return g
 }
}
extension LabStore {
 var filmStock:FilmStock?{renderer.stocks.first{$0.id==grade.film}}
 var syncTargets:[Clip]{clips.filter{selected.contains($0.id) && $0.id != active && !$0.offline}}
 var exportTargets:[Clip]{selected.isEmpty ? [activeClip].compactMap{$0}:clips.filter{selected.contains($0.id)}}
 func syncGroups(_ groups:Set<GradeGroup>){
  guard !projectBusy,active != nil,!groups.isEmpty else{return}
  let targets=Set(syncTargets.map(\.id))
  var old=[UUID:Grade](),updated=clips
  for i in updated.indices where targets.contains(updated[i].id){
   let prior=updated[i].grade
   let next=grade.applying(groups,to:prior)
   guard next != prior else{continue}
   old[updated[i].id]=prior;updated[i].grade=next;updated[i].status="已同步"
  }
  if old.isEmpty{message="所选参数已经一致";return}
  clips=updated;lastSync=old;persist();message="已同步 \(old.count) 条素材 · 保留各自的输入设置"
 }
 func revertSync(){
  guard !projectBusy else{return}
  let previous=active.flatMap{lastSync[$0]}
  undoSync()
  if previous != nil{undoStack=[];redoStack=[]}
  message="已撤回上一次同步"
 }
 func rate(_ clip:Clip,_ rating:Int){
  guard !projectBusy,let i=clips.firstIndex(where:{$0.id==clip.id}) else{return}
  clips[i].rating=min(5,max(0,rating));persist()
 }
 func saveVersion(_ name:String){
  guard !projectBusy,let i=clips.firstIndex(where:{$0.id==active}) else{return}
  var versions=clips[i].versions ?? []
  let title=name.trimmingCharacters(in:.whitespacesAndNewlines)
  versions.append(LookVersion(title:title.isEmpty ? "版本 \(versions.count+1)":String(title.prefix(60)),grade:grade))
  clips[i].versions=versions;persist();message="已保存当前素材的调色版本"
 }
 func restoreVersion(_ v:LookVersion){
  guard !projectBusy,activeClip?.versions?.contains(where:{$0.id==v.id})==true else{return}
  lastHistory = .distantPast;bypass=false;change(v.grade);schedulePreview();message="已恢复 \(v.title) · 可撤销"
 }
 func deleteVersion(_ id:UUID){
  guard !projectBusy,let i=clips.firstIndex(where:{$0.id==active}) else{return}
  clips[i].versions?.removeAll{$0.id==id};persist()
 }
}
extension Clip {var offline:Bool{status=="素材离线" || width<=0 || height<=0}}

struct SyncSheet:View {
 @ObservedObject var store:LabStore
 @State private var groups=GradeGroup.defaults
 @Environment(\.dismiss) var dismiss
 var body:some View {
  VStack(alignment:.leading,spacing:15){
   Text("同步调色").font(.title2.weight(.semibold))
   Text("从「\(store.activeClip?.name ?? "")」复制到其他 \(store.syncTargets.count) 条在线素材").foregroundStyle(muted).lineLimit(2)
   Divider()
   ForEach(GradeGroup.allCases){g in
    Toggle(g.rawValue,isOn:Binding(get:{groups.contains(g)},set:{if $0{groups.insert(g)}else{groups.remove(g)}}))
   }
   Text("始终保留各自的输入曲线和码值。同步后可以撤回，离线素材会跳过。").font(.system(size:11)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
   HStack{Button("取消"){dismiss()}.keyboardShortcut(.cancelAction);Spacer()
    Button("同步到 \(store.syncTargets.count) 条"){store.syncGroups(groups);dismiss()}.buttonStyle(LabButton(primary:true))
     .disabled(groups.isEmpty || store.syncTargets.isEmpty || store.activeClip?.offline != false)
   }
  }.padding(26).frame(width:398).background(panelColor).preferredColorScheme(.dark)
 }
}
struct VersionSheet:View {
 @ObservedObject var store:LabStore
 @Environment(\.dismiss) var dismiss
 @State var name=""
 @State var deletion:UUID?
 var body:some View {
  VStack(alignment:.leading,spacing:15){
   HStack{Text("调色版本").font(.title2.weight(.semibold));Spacer();Button("完成"){dismiss()}.keyboardShortcut(.cancelAction)}
   Text(store.activeClip?.name ?? "").foregroundStyle(muted).lineLimit(1)
   HStack{TextField("版本名称",text:$name).onSubmit{save()};Button("保存当前"){save()}.buttonStyle(LabButton(primary:true))}
   Divider()
   if (store.activeClip?.versions ?? []).isEmpty{
    Text("版本随工程保存。可以尝试不同的胶片，再恢复喜欢的调色。").foregroundStyle(muted)
   }else{
    ScrollView{VStack(spacing:7){
     ForEach((store.activeClip?.versions ?? []).reversed()){v in
      HStack{VStack(alignment:.leading,spacing:4){Text(v.title).lineLimit(1);Text(store.renderer.stocks.first{$0.id==v.grade.film}?.name ?? v.grade.film).font(.caption).foregroundStyle(muted)}
       Spacer();Button(v.grade==store.grade ? "当前":"恢复"){store.restoreVersion(v);dismiss()}.disabled(v.grade==store.grade)
       StudioIcon("trash","删除版本"){deletion=v.id}
      }.padding(8).background(.white.opacity(0.045),in:RoundedRectangle(cornerRadius:6))
     }
    }}.frame(height:240)
   }
  }.padding(24).frame(width:445).background(panelColor).preferredColorScheme(.dark)
   .alert("删除这个调色版本？",isPresented:Binding(get:{deletion != nil},set:{if !$0{deletion=nil}}),presenting:deletion){id in
    Button("删除",role:.destructive){store.deleteVersion(id)};Button("取消",role:.cancel){}
   }
 }
 func save(){store.saveVersion(name);name=""}
}

