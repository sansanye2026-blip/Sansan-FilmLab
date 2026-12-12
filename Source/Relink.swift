import AppKit
import AVFoundation
import UniformTypeIdentifiers

// Work on a copy of the embedded edit. The original NLE document is never opened for writing.
private struct RelinkReference {
 var width:Int
 var height:Int
 var duration:Double

 mutating func supplement(from parent:XMLElement) throws {
  var w:Int?,h:Int?,seconds:Double?
  if parent.name=="file" {
   func number(_ xpath:String) throws -> Double? {
    guard let s=try parent.nodes(forXPath:xpath).first?.stringValue else{return nil}
    return Double(s.trimmingCharacters(in:.whitespacesAndNewlines))
   }
   w=try number("media/video/samplecharacteristics/width | width").flatMap(Int.init(exactly:))
   h=try number("media/video/samplecharacteristics/height | height").flatMap(Int.init(exactly:))
   if let frames=try number("duration"),let rate=try number("rate/timebase"),rate>0 {
    let ntsc=try parent.nodes(forXPath:"rate/ntsc").first?.stringValue?.uppercased()=="TRUE"
    seconds=frames*(ntsc ? 1.001:1)/rate
   }
  }else if let asset=(parent.name=="asset" ? parent:parent.parent as? XMLElement),asset.name=="asset" {
   if let id=asset.attribute(forName:"format")?.stringValue,
      let format=(asset.parent as? XMLElement)?.elements(forName:"format").first(where:{$0.attribute(forName:"id")?.stringValue==id}){
    w=format.attribute(forName:"width")?.stringValue.flatMap(Int.init)
    h=format.attribute(forName:"height")?.stringValue.flatMap(Int.init)
   }
   if let s=asset.attribute(forName:"duration")?.stringValue{seconds=try ExchangeXML.parseTime(s).seconds}
  }
  if width<=0,let w,w>0{width=w}
  if height<=0,let h,h>0{height=h}
  if duration<=0,let seconds,seconds.isFinite,seconds>0{duration=seconds}
 }

 mutating func relink(_ template:ExchangeTemplate,old:String,target:URL) throws -> ExchangeTemplate {
  var result=template
  let doc=try ExchangeXML.document(template.xml)
  guard let i=result.videos.firstIndex(where:{ExchangeXML.canonical($0)==old}) else{
   throw LabError(message:"工程索引里找不到这条素材，未更改工程。")
  }
  var count=0
  for node in try ExchangeXML.nodes(doc) {
   guard let parent=node.parent as? XMLElement,let src=node.stringValue else{continue}
   if parent.name=="media-rep",parent.attribute(forName:"kind")?.stringValue != "original-media"{continue}
   let url=try ExchangeXML.resolve(src,directory:template.directory)
   guard ExchangeXML.canonical(url.path)==old else{continue}
   if width<=0 || height<=0 || duration<=0{try supplement(from:parent)}
   node.stringValue=target.absoluteString
   // A Final Cut bookmark would still locate the original volume after the URL changed.
   if parent.name=="media-rep" || parent.name=="asset" {
    for bookmark in parent.elements(forName:"bookmark"){bookmark.detach()}
   }
   count+=1
  }
  guard count>0 else{throw LabError(message:"工程 XML 里找不到对应的原始媒体引用，未更改工程。")}
  result.videos[i]=target.path
  // Keep a newline after DOCTYPE. With an adjacent root element Foundation can
  // drop the closing '>' when round-tripping the document a second time.
  doc.isStandalone=false
  result.xml=doc.xmlString(options:.nodePreserveAll)
   .replacingOccurrences(of:"<!DOCTYPE \(template.kind)><",with:"<!DOCTYPE \(template.kind)>\n<")
  _ = try ExchangeXML.document(result.xml)
  return result
 }
}

private struct RelinkResult {
 let old:String
 let url:URL
 let width:Int
 let height:Int
 let duration:Double
 let fps:Double
 let template:ExchangeTemplate?

 static func inspect(_ source:Clip,to input:URL,others:[String],edit:ExchangeTemplate?) async throws -> Self {
  let old=ExchangeXML.canonical(source.path)
  let url=input.standardizedFileURL.resolvingSymlinksInPath()
  guard input.isFileURL,FileManager.default.isReadableFile(atPath:url.path),
        let info=try? url.resourceValues(forKeys:[.isRegularFileKey,.fileResourceIdentifierKey]),info.isRegularFile==true else{
   throw LabError(message:"无法读取所选视频，请检查文件位置和访问权限。")
  }
  for path in others {
   let other=URL(fileURLWithPath:path)
   let id=try? other.resourceValues(forKeys:[.fileResourceIdentifierKey]).fileResourceIdentifier
   if ExchangeXML.canonical(path)==url.path || (id != nil && info.fileResourceIdentifier?.isEqual(id)==true) {
    throw LabError(message:"“\(url.lastPathComponent)”已经在当前工程中，请选择这条离线素材对应的原片。")
   }
  }
  var reference=RelinkReference(width:source.width,height:source.height,duration:source.duration)
  let updated=try edit.map{try reference.relink($0,old:old,target:url)}
  if reference.width<=0 || reference.height<=0 || reference.duration<=0 {
   guard source.name.caseInsensitiveCompare(url.lastPathComponent) == .orderedSame else{
    throw LabError(message:"原工程的尺寸或时长信息不完整，请选择与“\(source.name)”同名的原片。")
   }
  }
  let asset=AVURLAsset(url:url)
  guard let track=try await asset.loadTracks(withMediaType:.video).first else{throw LabError(message:"所选文件没有可读取的视频轨道。")}
  let range=try await track.load(.timeRange)
  let duration=edit == nil ? try await asset.load(.duration).seconds:range.duration.seconds
  guard range.duration.seconds.isFinite,range.duration.seconds>0,duration.isFinite,duration>0 else{throw LabError(message:"所选视频的时长无效。")}
  let media=try await ExchangeMedia.read(url)
  let fps=edit == nil ? Double(try await track.load(.nominalFrameRate)):1/media.frameDuration.seconds
  guard media.width>0,media.height>0,
        (reference.width<=0 || media.width==reference.width),(reference.height<=0 || media.height==reference.height) else{
   throw LabError(message:"尺寸不匹配。原片为 \(reference.width) × \(reference.height)，所选视频为 \(media.width) × \(media.height)。")
  }
  if reference.duration>0,abs(reference.duration-duration)>media.frameDuration.seconds+0.001 {
   throw LabError(message:String(format:"时长不匹配。原片为 %.3f 秒，所选视频为 %.3f 秒。",reference.duration,duration))
  }
  // A readable header alone does not guarantee that macOS can decode this codec.
  let generator=AVAssetImageGenerator(asset:asset)
  generator.maximumSize=CGSize(width:256,height:256)
  _ = try await generator.image(at:range.start)
  return Self(old:old,url:url,width:media.width,height:media.height,duration:duration,
              fps:fps.isFinite && fps>0 ? fps:1/media.frameDuration.seconds,template:updated)
 }
}

extension LabStore {
 func relink(_ clip:Clip) {
  guard !projectBusy else{return}
  let owner=currentProjectID
  let panel=NSOpenPanel()
  panel.prompt="重新链接"
  panel.message="选择“\(clip.name)”对应的原片。将保留调色和版本，仅更新本工程。"
  panel.canChooseDirectories=false
  panel.allowsMultipleSelection=false
  panel.allowedContentTypes=[.movie,.mpeg4Movie,.quickTimeMovie]+[UTType(filenameExtension:clip.url.pathExtension)].compactMap{$0}
  Task { [weak self] in
   guard await panel.begin() == .OK,let url=panel.url,let self,self.currentProjectID==owner else{return}
   do{try await self.relink(clip,to:url)}
   catch{if self.currentProjectID==owner{self.errorMessage=error.localizedDescription}}
  }
 }

 func relink(_ clip:Clip,to url:URL,loadPreview:Bool=true) async throws {
  guard !projectBusy,!persistenceBlocked else{throw LabError(message:"当前工程正在处理或无法保存，请稍后重新链接。")}
  let owner=currentProjectID,edit=interchange
  guard let original=clips.first(where:{$0.id==clip.id && $0.path==clip.path}) else{throw LabError(message:"当前工程中找不到这条素材。")}
  let others=clips.filter{$0.id != original.id}.map(\.path)
  isImporting=true
  defer{isImporting=false}
  let result=try await Task.detached(priority:.userInitiated){
   try await RelinkResult.inspect(original,to:url,others:others,edit:edit)
  }.value
  try Task.checkCancellation()
  guard owner==currentProjectID,!isExporting,interchange==edit,
        let index=clips.firstIndex(where:{$0.id==original.id && $0.path==original.path}) else{
   throw LabError(message:"当前工程或素材已变更，请重新选择。")
  }
  var fixed=clips[index]
  fixed.path=result.url.path
  fixed.width=result.width;fixed.height=result.height;fixed.fps=result.fps;fixed.duration=result.duration
  fixed.status="就绪"
  var snapshot=projectSnapshot()
  snapshot.clips[index]=fixed;snapshot.interchange=result.template;snapshot.resumePath=nil
  try writeProject(snapshot,makeActive:true)
  saveTask?.cancel()
  clips[index]=fixed;interchange=result.template;resumeFolder=nil
  lastOutputs[result.old]=nil
  thumbnails[fixed.id]=nil
  if loadPreview {
   makeThumbnail(fixed)
   if active==fixed.id {
    currentTime=0
    rebuildPlayer(newAsset:true)
    prepareFilmThumbnails()
   }
  }
  message="已重新链接 · \(fixed.name)"
 }
}
