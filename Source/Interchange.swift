import Foundation
import AVFoundation
import AppKit
import UniformTypeIdentifiers

struct ExchangeTemplate:Codable,Equatable {
 var name:String;var xml:String;var directory:String;var kind:String;var videos:[String]
}
struct ExchangeMedia {
 var url:URL;var width:Int;var height:Int;var frames:Int64;var frameDuration:CMTime;var channels:Int;var sampleRate:Int;var color:String
 var duration:CMTime = .zero
 var start:CMTime = .zero
 var startText:String{"\(start.value)/\(start.timescale)s"}
 var seconds:Double{duration.seconds}
 var time:String{"\(duration.value)/\(duration.timescale)s"}
 var frameTime:String{"\(frameDuration.value)/\(frameDuration.timescale)s"}
 var timebase:Int{Int((1/frameDuration.seconds).rounded())}
 var ntsc:Bool{abs(frameDuration.seconds*Double(timebase)-1)>0.0001}
 static func read(_ url:URL,color:String="sdr") async throws->ExchangeMedia {
  let asset=AVURLAsset(url:url)
  guard let v=try await asset.loadTracks(withMediaType:.video).first else{throw LabError(message:"XML素材没有视频轨道：\(url.lastPathComponent)")}
  let range=try await v.load(.timeRange),size=try await v.load(.naturalSize),transform=try await v.load(.preferredTransform)
  var fd=try await v.load(.minFrameDuration)
  // minFrameDuration is the shortest quantized sample, not necessarily the
  // nominal edit rate (e.g. 59.94 fps MOV on a 600 Hz track reports 1/60).
  let fps=Double(try await v.load(.nominalFrameRate))
  let editRates=[CMTime(value:1001,timescale:24000),CMTime(value:1,timescale:24),CMTime(value:1,timescale:25),CMTime(value:1001,timescale:30000),CMTime(value:1,timescale:30),CMTime(value:1,timescale:50),CMTime(value:1001,timescale:60000),CMTime(value:1,timescale:60),CMTime(value:1,timescale:100),CMTime(value:1001,timescale:120000),CMTime(value:1,timescale:120)]
  if fps.isFinite,fps>0,let reference=editRates.min(by:{abs(1/$0.seconds-fps)<abs(1/$1.seconds-fps)}),abs(1/reference.seconds-fps)/fps<0.005{fd=reference}
  else if !fd.isNumeric || fd.seconds<=0{fd=CMTime(value:1000,timescale:Int32(max(1,(max(1,fps)*1000).rounded())))}
  let extent=CGRect(origin:.zero,size:size).applying(transform)
  var channels=0,sampleRate=48000
  for audio in try await asset.loadTracks(withMediaType:.audio){for desc in try await audio.load(.formatDescriptions){if let asbd=CMAudioFormatDescriptionGetStreamBasicDescription(desc){channels+=Int(asbd.pointee.mChannelsPerFrame);sampleRate=Int(asbd.pointee.mSampleRate);break}}}
  return ExchangeMedia(url:url,width:Int(abs(extent.width)),height:Int(abs(extent.height)),frames:max(1,Int64((range.duration.seconds/fd.seconds).rounded())),frameDuration:fd,channels:channels,sampleRate:sampleRate,color:color,duration:range.duration,start:try TimecodeMuxer.read(asset))
 }
}
enum ExchangeXML {
 static func canonical(_ path:String)->String{URL(fileURLWithPath:path).standardizedFileURL.resolvingSymlinksInPath().path}
 static func document(_ text:String)throws->XMLDocument {
  guard text.utf8.count<32*1024*1024,!text.uppercased().contains("<!ENTITY") else{throw LabError(message:"XML过大或包含外部实体定义，无法导入")}
  // NSXMLDocument can truncate the DOCTYPE when it abuts the root on a single line.
  let safe=text.replacingOccurrences(of:"<!DOCTYPE fcpxml><",with:"<!DOCTYPE fcpxml>\n<")
   .replacingOccurrences(of:"<!DOCTYPE xmeml><",with:"<!DOCTYPE xmeml>\n<")
  return try XMLDocument(xmlString:safe,options:[.nodePreserveAll,.nodeLoadExternalEntitiesNever])
 }
 static func resolve(_ value:String,directory:String)throws->URL {
  if value.hasPrefix("file:"){guard let u=URL(string:value),u.isFileURL,u.host==nil || u.host=="" || u.host=="localhost" else{throw LabError(message:"XML包含无法解析的素材地址")};return URL(fileURLWithPath:u.path).standardizedFileURL}
  if value.contains("://"){throw LabError(message:"XML引用远程素材，请先在剪辑软件中下载并重新链接")}
  return URL(fileURLWithPath:value.removingPercentEncoding ?? value,relativeTo:URL(fileURLWithPath:directory,isDirectory:true)).standardizedFileURL
 }
 static func nodes(_ d:XMLDocument)throws->[XMLNode]{try d.nodes(forXPath:"//asset/@src | //media-rep/@src | //pathurl")}
 static func load(_ input:URL)throws->ExchangeTemplate {
  let url=input.pathExtension.lowercased()=="fcpxmld" ? input.appendingPathComponent("Info.fcpxml"):input
  let text=try String(contentsOf:url,encoding:.utf8),doc=try document(text)
  guard let kind=doc.rootElement()?.name,["fcpxml","xmeml"].contains(kind) else{throw LabError(message:"请选择 Final Cut FCPXML 或 Premiere / Resolve 的 Final Cut Pro 7 XML")}
  var videos=[String]()
  for node in try nodes(doc){
   if let parent=node.parent as? XMLElement,parent.name=="media-rep",parent.attribute(forName:"kind")?.stringValue != "original-media"{continue}
   guard let value=node.stringValue else{continue};let media=try resolve(value,directory:url.deletingLastPathComponent().path)
   if ["mov","mp4","m4v","mxf","avi","mkv","mts","m2ts","webm","r3d","braw"].contains(media.pathExtension.lowercased()){
    let p=canonical(media.path);if !videos.contains(p){videos.append(p)}
   }
  }
  guard !videos.isEmpty else{throw LabError(message:"XML中没有可识别的视频素材路径")}
  return ExchangeTemplate(name:(input.pathExtension.lowercased()=="fcpxmld" ? input:url).deletingPathExtension().lastPathComponent,xml:text,directory:url.deletingLastPathComponent().path,kind:kind,videos:videos)
 }
 static func parseTime(_ text:String)throws->CMTime{let s=text.hasSuffix("s") ? String(text.dropLast()):text;let parts=s.split(separator:"/");guard let first=parts.first,let v=Int64(first),parts.count<=2 else{throw LabError(message:"XML时码无效")};let scale=parts.count==2 ? Int32(parts[1]):1;guard let scale,scale>0 else{throw LabError(message:"XML时码无效")};return CMTime(value:v,timescale:scale)}
 static func timecodes(_ template:ExchangeTemplate)throws->[String:CMTime]{
  guard template.kind=="fcpxml" else{return [:]};let doc=try document(template.xml);var result=[String:CMTime]()
  for node in try doc.nodes(forXPath:"//asset") {guard let asset=node as? XMLElement,let text=asset.attribute(forName:"start")?.stringValue else{continue};let time=try parseTime(text)
   let src=asset.attribute(forName:"src")?.stringValue ?? asset.elements(forName:"media-rep").first{$0.attribute(forName:"kind")?.stringValue=="original-media"}?.attribute(forName:"src")?.stringValue
   guard let src else{continue};let path=canonical(try resolve(src,directory:template.directory).path)
   if let old=result[path],CMTimeCompare(old,time) != 0{throw LabError(message:"同一素材在XML中有不同起始时码，请先在剪辑软件统一素材时码")};result[path]=time
  };return result
 }
 static func element(_ name:String,_ value:String?=nil,_ attributes:[String:String]=[:])->XMLElement {
  let e=XMLElement(name:name);if let value{e.stringValue=value};for (k,v) in attributes{e.addAttribute(XMLNode.attribute(withName:k,stringValue:v) as! XMLNode)};return e
 }
 static func attr(_ e:XMLElement,_ name:String,_ value:String){e.removeAttribute(forName:name);e.addAttribute(XMLNode.attribute(withName:name,stringValue:value) as! XMLNode)}
 static func color(_ c:String)->String{c=="pq" ? "9-16-9 (Rec. 2020 PQ)":(c=="hlg" ? "9-18-9 (Rec. 2020 HLG)":"1-1-1 (Rec. 709)")}
 static func write(_ root:XMLElement,to url:URL)throws {
  let doc=XMLDocument(rootElement:root);doc.characterEncoding="UTF-8";doc.version="1.0"
  let data=doc.xmlData(options:.nodePrettyPrint)
  let check=try XMLDocument(data:data,options:.nodeLoadExternalEntitiesNever)
  guard check.rootElement()?.name==doc.rootElement()?.name else{throw LabError(message:"生成 XML 校验失败")}
  try data.write(to:url,options:.atomic)
 }
 static func fcpxml(_ media:[ExchangeMedia],to url:URL)throws {
  guard let first=media.first else{throw LabError(message:"没有输出素材")}
  let root=element("fcpxml",nil,["version":"1.10"]),resources=element("resources"),library=element("library"),event=element("event",nil,["name":"FilmLab 调色素材"])
  root.addChild(resources);root.addChild(library);library.addChild(event)
  // Jianying's FCP importer needs a project/sequence/spine. Event-only
  // asset lists import into Final Cut but are reported as empty by Jianying.
  let project=element("project",nil,["name":"FilmLab 调色素材排列"])
  let sequence=element("sequence",nil,["format":"f1","tcStart":"0s","tcFormat":"NDF","audioLayout":"stereo","audioRate":"48k"])
  let spine=element("spine");project.addChild(sequence);sequence.addChild(spine)
  var elapsed=CMTime.zero;var cursor:Int64=0
  func time(_ frames:Int64)->String{let t=first.frameDuration;return "\(frames*t.value)/\(t.timescale)s"}
  for (i,m) in media.enumerated(){
   let f="f\(i+1)",a="a\(i+1)"
   resources.addChild(element("format",nil,["id":f,"name":"FFVideoFormatRateUndefined","width":"\(m.width)","height":"\(m.height)","frameDuration":m.frameTime,"colorSpace":color(m.color)]))
   var attrs=["id":a,"name":m.url.deletingPathExtension().lastPathComponent,"format":f,"start":m.startText,"duration":m.time,"hasVideo":"1","videoSources":"1"]
   if m.channels>0{attrs["hasAudio"]="1";attrs["audioSources"]="1";attrs["audioChannels"]="\(m.channels)";attrs["audioRate"]="\(m.sampleRate)"}
   let asset=element("asset",nil,attrs);asset.addChild(element("media-rep",nil,["kind":"original-media","src":m.url.absoluteString]));resources.addChild(asset)
   event.addChild(element("asset-clip",nil,["name":m.url.deletingPathExtension().lastPathComponent,"ref":a,"offset":"0s","start":m.startText,"duration":m.time,"format":f]))
   elapsed=CMTimeAdd(elapsed,m.duration)
   let boundary=max(cursor+1,Int64((elapsed.seconds/first.frameDuration.seconds).rounded()))
   spine.addChild(element("asset-clip",nil,["name":m.url.deletingPathExtension().lastPathComponent,"ref":a,"offset":time(cursor),"start":m.startText,"duration":time(boundary-cursor),"format":f]))
   cursor=boundary
  }
  attr(sequence,"duration",time(cursor));event.addChild(project);try write(root,to:url)
 }
 static func rate(_ m:ExchangeMedia)->XMLElement{let r=element("rate");r.addChild(element("timebase","\(m.timebase)"));r.addChild(element("ntsc",m.ntsc ? "TRUE":"FALSE"));return r}
 static func timecode(_ m:ExchangeMedia)->XMLElement{let n=Int64((m.start.seconds/m.frameDuration.seconds).rounded()),fps=Int64(m.timebase),seconds=n/fps;let label=String(format:"%02lld:%02lld:%02lld:%02lld",seconds/3600,(seconds/60)%60,seconds%60,n%fps);let t=element("timecode");t.addChild(element("string",label));t.addChild(element("frame","\(n)"));t.addChild(element("displayformat","NDF"));t.addChild(rate(m));return t}
 static func file(_ m:ExchangeMedia,id:String)->XMLElement {
  let f=element("file",nil,["id":id]);f.addChild(element("name",m.url.lastPathComponent));f.addChild(element("pathurl",m.url.absoluteString));f.addChild(rate(m));f.addChild(element("duration","\(m.frames)"));f.addChild(timecode(m))
  let media=element("media"),v=element("video"),sc=element("samplecharacteristics");sc.addChild(rate(m));sc.addChild(element("width","\(m.width)"));sc.addChild(element("height","\(m.height)"));sc.addChild(element("pixelaspectratio","square"));sc.addChild(element("fielddominance","none"));v.addChild(sc);media.addChild(v)
  if m.channels>0{let audio=element("audio"),sample=element("samplecharacteristics");sample.addChild(element("depth","24"));sample.addChild(element("samplerate","\(m.sampleRate)"));audio.addChild(sample);audio.addChild(element("channelcount","\(m.channels)"));media.addChild(audio)};f.addChild(media);return f
 }
 static func xmeml(_ inputs:[ExchangeMedia],to url:URL)throws {
  guard let first=inputs.first else{throw LabError(message:"没有输出素材")}
  let token=UUID().uuidString
  let root=element("xmeml",nil,["version":"5"]),seq=element("sequence",nil,["id":"filmlab-"+token])
  root.addChild(seq);seq.addChild(element("name","FilmLab 调色素材交接 · "+token.prefix(6)));seq.addChild(rate(first));var sequenceFormat=first;sequenceFormat.start = .zero;seq.addChild(timecode(sequenceFormat))
  let media=element("media"),video=element("video"),format=element("format"),sc=element("samplecharacteristics"),vtrack=element("track"),audio=element("audio")
  sc.addChild(rate(first));sc.addChild(element("width","\(first.width)"));sc.addChild(element("height","\(first.height)"));sc.addChild(element("pixelaspectratio","square"));sc.addChild(element("fielddominance","none"));format.addChild(sc);video.addChild(format);video.addChild(vtrack);media.addChild(video);media.addChild(audio)
  let channels=inputs.map{$0.channels}.max() ?? 0
  let atracks=(0..<channels).map{_ in element("track")};for t in atracks{audio.addChild(t)}
  var cursor:Int64=0;var elapsed=CMTime.zero
  for (i,m) in inputs.enumerated(){
   elapsed=CMTimeAdd(elapsed,m.duration)
   let boundary=Int64((elapsed.seconds/first.frameDuration.seconds).rounded())
   let length=max(1,boundary-cursor),vid="v\(i+1)",fileID="file\(i+1)"
   func item(_ id:String)->XMLElement {let e=element("clipitem",nil,["id":id]);e.addChild(element("name",m.url.lastPathComponent));e.addChild(element("duration","\(m.frames)"));e.addChild(rate(m));e.addChild(element("start","\(cursor)"));e.addChild(element("end","\(cursor+length)"));e.addChild(element("in","0"));e.addChild(element("out","\(m.frames)"));e.addChild(element("enabled","TRUE"));return e}
   let linkSpecs=[(vid,"video",1,i+1)]+(0..<m.channels).map{c in ("a\(i+1)-\(c+1)","audio",c+1,atracks[c].elements(forName:"clipitem").count+1)}
   func addLinks(_ e:XMLElement){for (ref,type,track,index) in linkSpecs{let l=element("link");l.addChild(element("linkclipref",ref));l.addChild(element("mediatype",type));l.addChild(element("trackindex","\(track)"));l.addChild(element("clipindex","\(index)"));e.addChild(l)}}
   let v=item(vid);v.addChild(file(m,id:fileID));addLinks(v);vtrack.addChild(v)
   for c in 0..<m.channels{let a=item("a\(i+1)-\(c+1)");a.addChild(element("file",nil,["id":fileID]));let source=element("sourcetrack");source.addChild(element("mediatype","audio"));source.addChild(element("trackindex","\(c+1)"));a.addChild(source);addLinks(a);atracks[c].addChild(a)}
   cursor+=length
  }
  seq.addChild(element("duration","\(cursor)"));seq.addChild(media);try write(root,to:url)
 }
 static func roundTrip(_ original:ExchangeTemplate,mapping:[String:URL],media:[String:ExchangeMedia],to url:URL)throws {
  let missing=original.videos.filter{mapping[$0]==nil};guard missing.isEmpty else{throw LabError(message:"原剪辑有\(missing.count)条视频未成功输出，未生成返回XML")}
  let doc=try document(original.xml)
  var changed=Set<String>()
  for node in try nodes(doc){
   guard let value=node.stringValue else{continue};let source=try resolve(value,directory:original.directory),path=canonical(source.path)
   if let target=mapping[path]{node.stringValue=target.absoluteString;changed.insert(path)
    var ancestor:XMLNode?=node.parent
    while let p=ancestor,p.name != "asset",p.name != "file"{ancestor=p.parent}
    if let asset=ancestor as? XMLElement {
     if asset.name=="asset"{asset.removeAttribute(forName:"uid");for proxy in (try? asset.nodes(forXPath:"media-rep[@kind='proxy-media'] | .//bookmark")) ?? []{proxy.detach()}
      if let m=media[path],let resources=asset.parent as? XMLElement {
       asset.removeAttribute(forName:"customLUTOverride");asset.removeAttribute(forName:"colorSpaceOverride")
       let id="filmlab-format-"+UUID().uuidString
       let oldID=asset.attribute(forName:"format")?.stringValue
       let oldFormat=resources.elements(forName:"format").first{$0.attribute(forName:"id")?.stringValue==oldID}
       let f=(oldFormat?.copy() as? XMLElement) ?? element("format")
       attr(f,"id",id);attr(f,"name","FFVideoFormatRateUndefined");attr(f,"width","\(m.width)");attr(f,"height","\(m.height)");attr(f,"colorSpace",color(m.color));if oldFormat==nil{attr(f,"frameDuration",m.frameTime)}
       resources.insertChild(f,at:0);attr(asset,"format",id)
      }
     }else if let m=media[path]{for n in (try? asset.nodes(forXPath:"media/video/samplecharacteristics/width | width")) ?? []{n.stringValue="\(m.width)"};for n in (try? asset.nodes(forXPath:"media/video/samplecharacteristics/height | height")) ?? []{n.stringValue="\(m.height)"}}
    }
   }else{node.stringValue=source.absoluteString}
  }
  // Host applications may reuse an old sequence or cached file by ID. Return a new edit.
  let suffix=" · FilmLab "+UUID().uuidString.prefix(6)
  if original.kind=="xmeml"{
   var ids=[String:String]()
   for node in try doc.nodes(forXPath:"//sequence/@id | //file/@id | //clipitem/@id | //clip/@id") {if let old=node.stringValue{if ids[old]==nil{ids[old]="filmlab-"+UUID().uuidString};node.stringValue=ids[old]}}
   for node in try doc.nodes(forXPath:"//linkclipref | //masterclipid"){if let old=node.stringValue,let new=ids[old]{node.stringValue=new}}
   for node in try doc.nodes(forXPath:"/xmeml/sequence/name | /xmeml/project/children/sequence/name"){node.stringValue=(node.stringValue ?? "剪辑")+suffix}
  }else{
   for project in try doc.nodes(forXPath:"//project"){if let e=project as? XMLElement{e.removeAttribute(forName:"uid");attr(e,"name",(e.attribute(forName:"name")?.stringValue ?? "剪辑")+suffix)}}
  }
  doc.isStandalone=false
  guard changed==Set(original.videos) else{throw LabError(message:"XML素材引用未全部更新")}
  let data=doc.xmlData(options:.nodePrettyPrint)
  let check=try XMLDocument(data:data,options:.nodeLoadExternalEntitiesNever)
  guard check.rootElement()?.name==doc.rootElement()?.name else{throw LabError(message:"生成 XML 校验失败")}
  try data.write(to:url,options:.atomic)
 }
}
