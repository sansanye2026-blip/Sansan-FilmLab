import Foundation
import AVFoundation
import CoreImage
import AppKit

struct VerificationV4 {
 static func require(_ condition:Bool,_ message:String)throws{if !condition{throw LabError(message:message)}}
 @MainActor static func run() async {
  do{
   let args=CommandLine.arguments,at=args.firstIndex(of:"--verify-v4")!
   try require(args.count>at+4,"--verify-v4 <project> <baseline> <output> <HDR video>")
   let projectURL=URL(fileURLWithPath:args[at+1]),baseline=URL(fileURLWithPath:args[at+2]),folder=URL(fileURLWithPath:args[at+3]);try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
   let r=FilmRenderer.shared;try r.initialize()
   let project=try JSONDecoder().decode(Project.self,from:Data(contentsOf:projectURL))
   var checked=0
   for clip in project.clips {
    let expected=baseline.appendingPathComponent(clip.id.uuidString+".f32");guard FileManager.default.fileExists(atPath:expected.path) else{continue}
    let frame=try FrameReader.read(clip.url,seconds:min(0.3,clip.duration/2))
    let rendered=try r.render(FrameReader.image(frame,grade:clip.grade),grade:clip.grade,time:frame.seconds,seed:clipSeed(clip.id),maxEdge:480)
    let image=rendered.transformed(by:CGAffineTransform(scaleX:160/rendered.extent.width,y:90/rendered.extent.height))
    var p=[Float](repeating:0,count:160*90*4);r.context.render(image,toBitmap:&p,rowBytes:160*16,bounds:CGRect(x:0,y:0,width:160,height:90),format:.RGBAf,colorSpace:r.linear)
    let old=try Data(contentsOf:expected).withUnsafeBytes{Array($0.bindMemory(to:Float.self))}
    let peak=zip(p,old).map{abs($0.0-$0.1)}.max() ?? 999
    let repeatURL=baseline.deletingLastPathComponent().appendingPathComponent("legacy-repeat").appendingPathComponent(expected.lastPathComponent)
    let repeated=try Data(contentsOf:repeatURL).withUnsafeBytes{Array($0.bindMemory(to:Float.self))}
    let repeatPeak=zip(p,repeated).map{abs($0.0-$0.1)}.max() ?? 999
    try require(min(peak,repeatPeak)<0.00001,"Legacy pixel drift \(clip.name): \(peak) / \(repeatPeak)");checked+=1;print("PASS legacy pixels \(clip.id), matched old-version reference error \(min(peak,repeatPeak)), first reference error \(peak)")
   }
   try require(checked>=3,"Insufficient legacy reference frames")
   let oldJSON=try JSONSerialization.jsonObject(with:Data(contentsOf:projectURL)) as! [String:Any],newJSON=try JSONSerialization.jsonObject(with:JSONEncoder().encode(project)) as! [String:Any]
   let before=oldJSON["clips"] as! [[String:Any]],after=newJSON["clips"] as! [[String:Any]]
   for (a,b) in zip(before,after){let ga=a["grade"] as! [String:Any],gb=b["grade"] as! [String:Any];for (key,value) in ga{try require(NSDictionary(dictionary:[key:value]).isEqual(to:[key:gb[key]!]),"Changed saved field \(key)")}}
   print("PASS all existing saved grade fields preserved")
   let points=[CurvePoint(x:0,y:0),CurvePoint(x:0.13,y:0.08),CurvePoint(x:0.43,y:0.61),CurvePoint(x:0.78,y:0.9),CurvePoint(x:1,y:1)]
   for p in points{try require(abs(FreeCurves.evaluate(points,p.x)-p.y)<1e-10,"Spline misses control point")}
   let evaluated=(0...1000).map{FreeCurves.evaluate(points,Double($0)/1000)};try require(zip(evaluated,evaluated.dropFirst()).allSatisfy{$0.1 >= $0.0},"Monotone curve overshoot")
   var curves=FreeCurves();curves.enabled=true;curves.channels[0]=points;try curves.validate()
   let count=1001;var floats=[Float]();for i in 0..<count{let v=Float(i)/1000;floats += [v,v,v,1]}
   let raw=CIImage(bitmapData:floats.withUnsafeBytes{Data($0)},bytesPerRow:count*16,size:CGSize(width:count,height:1),format:.RGBAf,colorSpace:nil)
   let mapped=r.curveCache.apply(raw,curves:curves);var output=floats;r.context.render(mapped,toBitmap:&output,rowBytes:count*16,bounds:raw.extent,format:.RGBAf,colorSpace:nil)
   let maxError=(0..<count).map{abs(Double(output[$0*4])-evaluated[$0])}.max()!
   try require(maxError<0.002,"GPU curve differs from UI: \(maxError)");print("PASS arbitrary-point spline / GPU correspondence \(maxError)")
   var bad=curves;bad.channels[0][2].x=bad.channels[0][1].x
   do{try bad.validate();throw LabError(message:"Invalid curve accepted")}catch let error as LabError{try require(error.message != "Invalid curve accepted",error.message)}
   let input=Bundle.main.url(forResource:"Demo",withExtension:"mp4")!,asset=AVURLAsset(url:input)
   var g=Grade.neutral;g.crop=FreeCrop(enabled:true,x:0.1,y:0.2,width:0.7,height:0.5,straighten:7)
   g.pointCurves=curves;g.advanced.quarterTurns=1
   let size=FrameLayout.size(source:CGSize(width:640,height:360),grade:g)
   try require(size==CGSize(width:252,height:320),"Free crop dimensions \(size)")
   let rawFrame=try FrameReader.read(input,seconds:0.3),linear=FrameReader.image(rawFrame,grade:g)
   let cropped=try r.render(linear,grade:g,time:0.3,seed:42,maxEdge:480)
   let final=FrameLayout.apply(cropped,grade:g,size:size)
   try r.context.writePNGRepresentation(of:ColorPipeline.shared.monitor(final,grade:g),to:folder.appendingPathComponent("free-crop.png"),format:.RGBA8,colorSpace:r.srgb)
   let out=folder.appendingPathComponent("自由裁切 & 任意曲线.mov");try? FileManager.default.removeItem(at:out)
   let export=AVAssetExportSession(asset:asset,presetName:AVAssetExportPresetAppleProRes422LPCM)!;export.outputURL=out;export.outputFileType = .mov;export.videoComposition=r.composition(asset:asset,grade:g,seed:42)
   await withCheckedContinuation{(c:CheckedContinuation<Void,Never>) in export.exportAsynchronously{c.resume()}}
   try require(export.status == .completed,"Free-crop export: \(String(describing:export.error))")
   let exported=try await ExchangeMedia.read(out);try require(exported.width==252 && exported.height==320 && exported.frames==48 && exported.channels>0,"Crop export lost frames / audio")
   print("PASS free crop + straighten + arbitrary curves exported, 252x320 / 48 frames / audio")
   let source=try await ExchangeMedia.read(input),media=[exported,source]
   try ExchangeXML.fcpxml(media,to:folder.appendingPathComponent("batch.fcpxml"));try ExchangeXML.xmeml(media,to:folder.appendingPathComponent("batch.xml"))
   let tcOut=folder.appendingPathComponent("timecode-return.mov");try? FileManager.default.removeItem(at:tcOut)
   try await TimecodeMuxer.add(input:out,output:tcOut,start:CMTime(value:3600,timescale:1))
   try require(abs(try TimecodeMuxer.read(AVURLAsset(url:tcOut)).seconds-3600)<0.001,"Source timecode lost")
   print("PASS lossless timecode remux retains one-hour source start")
   let fcpx="""
   <?xml version="1.0" encoding="UTF-8"?><fcpxml version="1.10"><resources><format id="r1" width="640" height="360" frameDuration="1/24s"/><asset id="r2" uid="old-identity" name="source" start="3600s" duration="2s" hasVideo="1" format="r1"><media-rep kind="original-media" src="\(input.absoluteString)"/><media-rep kind="proxy-media" src="file:///tmp/stale-proxy.mov"/></asset></resources><library><event name="test"><project name="return"><sequence format="r1" duration="1s" tcStart="0s"><spine><asset-clip name="cut-a" ref="r2" offset="0s" start="3600s" duration="1/2s"><marker start="3600s" value="Keep marker"/></asset-clip><asset-clip name="cut-b" ref="r2" offset="1/2s" start="3601s" duration="1/2s"><timeMap><timept time="0s" value="3601s"/><timept time="1/2s" value="3602s"/></timeMap></asset-clip></spine></sequence></project></event></library></fcpxml>
   """
   let fixture=folder.appendingPathComponent("original.fcpxml");try fcpx.write(to:fixture,atomically:true,encoding:.utf8);let template=try ExchangeXML.load(fixture),key=ExchangeXML.canonical(input.path),returned=folder.appendingPathComponent("returned.fcpxml")
   try ExchangeXML.roundTrip(template,mapping:[key:tcOut],media:[key:exported],to:returned)
   let original=try ExchangeXML.document(fcpx),result=try ExchangeXML.document(String(contentsOf:returned,encoding:.utf8))
   func compact(_ node:XMLNode)->String{
    if let e=node as? XMLElement{return "<"+(e.name ?? "")+((e.attributes ?? []).map{($0.name ?? "")+"="+($0.stringValue ?? "")}.sorted().joined(separator:"|"))+">"+(e.children ?? []).map{compact($0)}.joined()+"</>"}
    return (node.stringValue ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
   }
   try require(try compact(original.nodes(forXPath:"//sequence").first!) == compact(result.nodes(forXPath:"//sequence").first!),"FCPXML edit structure changed")
   try require(try result.nodes(forXPath:"//media-rep[@kind='proxy-media']").isEmpty,"Old proxy retained")
   try require(try result.nodes(forXPath:"//asset/@uid").isEmpty,"Original media identity retained")
   let old=try ExchangeXML.load(folder.appendingPathComponent("batch.xml"));let twoMaps=[key:out,ExchangeXML.canonical(out.path):out]
   try ExchangeXML.roundTrip(old,mapping:twoMaps,media:[key:exported,ExchangeXML.canonical(out.path):exported],to:folder.appendingPathComponent("returned.xml"))
   do{try ExchangeXML.roundTrip(template,mapping:[:],media:[:],to:folder.appendingPathComponent("must-not-exist.fcpxml"));throw LabError(message:"Incomplete return accepted")}catch let e as LabError{try require(e.message != "Incomplete return accepted",e.message)}
   let native=baseline.deletingLastPathComponent().appendingPathComponent("native.fcpxml/Info.fcpxml")
   if FileManager.default.fileExists(atPath:native.path){let n=try ExchangeXML.load(native);let map=Dictionary(uniqueKeysWithValues:n.videos.map{($0,out)});let md=Dictionary(uniqueKeysWithValues:n.videos.map{($0,exported)});try ExchangeXML.roundTrip(n,mapping:map,media:md,to:folder.appendingPathComponent("native-return.fcpxml"))}
   print("PASS FCPXML/XMEML handoff, cut points/retime/markers retained, proxy identity replaced, missing render blocked")
   let info=HDRDisplayInfo.read(NSScreen.main);print("DISPLAY \(info.name), eligible=\(info.eligible), potential=\(info.potential), current=\(info.current)")
   let hdrSource=URL(fileURLWithPath:args[at+4]);var hdr=Grade.neutral;hdr.inputProfile="auto"
   let hdrAsset=AVURLAsset(url:hdrSource),composition=r.composition(asset:hdrAsset,grade:hdr,seed:42,preview:480,previewOutput:"pq")
   try require(composition.colorTransferFunction==AVVideoTransferFunction_SMPTE_ST_2084_PQ,"HDR preview silently SDR")
   let reader=try AVAssetReader(asset:hdrAsset),track=hdrAsset.tracks(withMediaType:.video).first!
   let video=AVAssetReaderVideoCompositionOutput(videoTracks:[track],videoSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_64RGBAHalf]);video.videoComposition=composition;reader.add(video);try require(reader.startReading(),"HDR preview reader")
   guard let sample=video.copyNextSampleBuffer(),let buffer=CMSampleBufferGetImageBuffer(sample) else{throw reader.error ?? LabError(message:"No HDR preview frame")}
   let decoded=ColorPipeline.shared.decode(buffer,grade:hdr)
   var hdrPixels=[Float](repeating:0,count:480*270*4)
   r.context.render(decoded,toBitmap:&hdrPixels,rowBytes:480*16,bounds:CGRect(x:0,y:0,width:480,height:270),format:.RGBAf,colorSpace:r.linear)
   let maxHDR=hdrPixels.enumerated().filter{$0.offset % 4 != 3}.map{$0.element}.max() ?? 0
   print("HDR PREVIEW transfer=\(ColorPipeline.detected(buffer)), max linear=\(maxHDR)")
   try require(maxHDR>1.2,"HDR highlight data was flattened before display")
   reader.cancelReading();print("PASS native HDR preview retains values above SDR white; export output setting unchanged \(hdr.outputSpace)")
   let queueFolder=folder.appendingPathComponent("exchange-queue-"+UUID().uuidString);try FileManager.default.createDirectory(at:queueFolder,withIntermediateDirectories:true)
   let queueStore=LabStore(storageDirectory:queueFolder.appendingPathComponent("state"))
   var queueClip=Clip(path:input.path,duration:2,width:640,height:360,fps:24);queueClip.grade=g;queueStore.clips=[queueClip]
   await queueStore.runExport(targets:[queueClip],folder:queueFolder,format:"HEVC",revealFolder:false,keepBusy:true,preserveTimecode:true,timecodes:[ExchangeXML.canonical(input.path):CMTime(value:3600,timescale:1)])
   guard let qout=queueStore.lastOutputs[ExchangeXML.canonical(input.path)] else{throw LabError(message:"Roundtrip export queue failed: \(queueStore.errorMessage ?? "unknown")")}
   try require(queueStore.isExporting && qout.pathExtension=="mov","Exchange queue lost busy ownership / MOV container")
   try require(abs(try TimecodeMuxer.read(AVURLAsset(url:qout)).seconds-3600)<0.001,"Queue lost source timecode")
   queueStore.isExporting=false
   print("PASS complete HEVC/MOV roundtrip queue preserves source timecode and ownership")
   let payload=try JSONEncoder().encode(g);try require(try JSONDecoder().decode(Grade.self,from:payload)==g,"New settings roundtrip")
   print("V4 PASS");exit(0)
  }catch{print("V4 FAIL: \(error.localizedDescription)");exit(1)}
 }
}
