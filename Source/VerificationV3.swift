import Foundation
import CoreImage
import AVFoundation

struct VerificationV3 {
 @MainActor static func run() async {
  do{
   let args=CommandLine.arguments,at=args.firstIndex(of:"--verify-v3")!
   let url=URL(fileURLWithPath:args[at+1]),folder=URL(fileURLWithPath:args[at+2]);try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
   let r=FilmRenderer.shared;try r.initialize()
   guard FilmRenderer.channelCurve != nil else{throw LabError(message:"Channel curve kernel failed")}
   let frame=try FrameReader.read(url,seconds:0.3),source=FrameReader.image(frame,grade:Grade())
   let old=try JSONDecoder().decode(Grade.self,from:Data("{\"yellow\":0.3,\"couplers\":2.0}".utf8))
   guard old.advanced.filterScale==1,old.yellow==0.3,old.couplers==2 else{throw LabError(message:"Migration")}
   print("PASS legacy grading values preserved; new filter scale 40 CC")
   func pixels(_ image:CIImage)->[UInt8]{let small=image.transformed(by:CGAffineTransform(scaleX:160/image.extent.width,y:90/image.extent.height));var p=[UInt8](repeating:0,count:160*90*4);r.context.render(small,toBitmap:&p,rowBytes:640,bounds:CGRect(x:0,y:0,width:160,height:90),format:.RGBA8,colorSpace:r.srgb);return p}
   func render(_ g:Grade)throws->CIImage{try r.render(source,grade:g,time:0.3,seed:42,maxEdge:480)}
   var g=Grade();g.grain=0
   let baseline=pixels(try render(g))
   var tests:[(String,Grade)]=[]
   var v=g;v.advanced.postTemperature=9500;tests.append(("post-WB",v))
   v=g;v.advanced.brightness=0.15;tests.append(("brightness",v))
   v=g;v.advanced.redCurve[2]=0.7;tests.append(("red-curve",v))
   v=g;v.advanced.lumaCurve[2]=0.7;tests.append(("luma-curve",v))
   v=g;v.advanced.masterB=0.1;tests.append(("master-wheel",v))
   v=g;v.yellow=0.3;tests.append(("40CC-yellow",v))
   v=g;v.advanced.antiHalation=false;tests.append(("anti-halation-layer",v))
   v=g;v.advanced.halationOn=false;tests.append(("halation-switch",v))
   v=g;v.grain=1;tests.append(("grain",v))
   v=g;v.advanced.dateOn=true;tests.append(("date-back",v))
   v=g;v.advanced.printMode="digital";tests.append(("digital-intermediate",v))
   v=g;v.advanced.printMode="scan";tests.append(("scan-film",v))
   v=g;v.film="cinestill_800t";tests.append(("cinestill-catalog",v))
   for (name,look) in tests{let out=try render(look),p=pixels(out);let mae=zip(baseline,p).map{abs(Double($0.0)-Double($0.1))}.reduce(0,+)/Double(p.count);guard mae>0.005 else{throw LabError(message:"No pixel effect: \(name)")};print("PASS \(name) MAE \(mae)")}
   for gate in FilmGate.sizes {
    var look=g;look.frameStyle="negative";look.advanced.edgeFormat=gate.0;look.advanced.edgeLeaks=0.3
    let out=try render(look),again=try render(look)
    guard out.extent.width>0,pixels(out)==pixels(again) else{throw LabError(message:"Unstable film edge \(gate.0)")}
    let final=FrameLayout.apply(out,grade:look,size:CGSize(width:640,height:360))
    try r.context.writePNGRepresentation(of:ColorPipeline.shared.monitor(final,grade:look),to:folder.appendingPathComponent("edge-\(gate.0).png"),format:.RGBA8,colorSpace:r.srgb)
    print("PASS physical edge \(gate.0), expanded \(out.extent.size), stable seed")
   }
   let meter=try r.latitude(source,grade:g,seed:42,meter:true)
   guard let methods=meter["exposure_ev_by_method"] as? [String:Double],methods.count==4,methods.values.allSatisfy({$0.isFinite}) else{throw LabError(message:"Meter methods")}
   print("PASS four fixed-frame metering methods")
   let report=try r.latitude(source,grade:g,seed:42);try JSONSerialization.data(withJSONObject:report,options:.prettyPrinted).write(to:folder.appendingPathComponent("latitude.json"));guard report["medium"] != nil,report["fit"] != nil else{throw LabError(message:"Latitude schema")};print("PASS measured scene latitude")
   let asset=AVURLAsset(url:url)
   for edge in [480.0,720,1280]{let c=r.composition(asset:asset,grade:g,seed:42,preview:edge);guard max(c.renderSize.width,c.renderSize.height)<=edge else{throw LabError(message:"Preview resolution")}}
   print("PASS preview resolution follows selection")
   for (name,aspect,style) in [("real-edge","16:9","negative"),("portrait-paper","9:16","paper")] {
    var look=g;look.aspect=aspect;look.frameStyle=style;look.advanced.dateOn=true
    let dest=folder.appendingPathComponent(name+".mov");try? FileManager.default.removeItem(at:dest)
    let export=AVAssetExportSession(asset:asset,presetName:AVAssetExportPresetAppleProRes422LPCM)!
    export.videoComposition=r.composition(asset:asset,grade:look,seed:42);export.outputURL=dest;export.outputFileType = .mov
    await withCheckedContinuation{(c:CheckedContinuation<Void,Never>) in export.exportAsynchronously{c.resume()}}
    guard export.status == .completed else{throw export.error ?? LabError(message:"Export failed")}
    let result=AVURLAsset(url:dest);guard abs(result.duration.seconds-asset.duration.seconds)<0.08 else{throw LabError(message:"Duration")};let track=result.tracks(withMediaType:.video).first!;let size=FrameLayout.size(source:source.extent.size,grade:look);guard track.naturalSize==size else{throw LabError(message:"Dimensions")};print("PASS export \(name) \(size), duration \(result.duration.seconds)")
   }
   print("V3 PASS");exit(0)
  }catch{print("V3 FAIL: \(error.localizedDescription)");exit(1)}
 }
}
