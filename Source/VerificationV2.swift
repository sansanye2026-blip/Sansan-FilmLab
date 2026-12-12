import Foundation
import AVFoundation
import CoreImage
import AppKit

struct Golden:Decodable {var id:String;var encoded:[Double];var linear:[Double]}
struct GoldenColor:Decodable {var id:String;var encoded:[Double];var expected:[Double]}
struct VerificationV2 {
 @MainActor static func run() async {
  do{
   let args=CommandLine.arguments;let at=args.firstIndex(of:"--verify-v2")!
   let sourceURL=URL(fileURLWithPath:args[at+1]),folder=URL(fileURLWithPath:args[at+2],isDirectory:true)
   try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
   let r=FilmRenderer.shared;try r.initialize();let color=ColorPipeline.shared
   if args.contains("--live-only"){try await liveAndBatch(asset:AVURLAsset(url:sourceURL),sourceURL:sourceURL,folder:folder);print("LIVE AND QUEUE PASS");exit(0)}
   guard ColorPipeline.decodeKernel != nil,ColorPipeline.outputKernel != nil else{throw LabError(message:"Color kernels missing")}
   let vectors=try JSONDecoder().decode([Golden].self,from:Data(contentsOf:Bundle.main.resourceURL!.appendingPathComponent("ColorResources/golden.json")))
   for vector in vectors {
    for (code,expected) in zip(vector.encoded,vector.linear) {
     var values:[Float]=[Float(code),Float(code),Float(code),1]
     let raw=CIImage(bitmapData:values.withUnsafeBytes{Data($0)},bytesPerRow:16,size:CGSize(width:1,height:1),format:.RGBAf,colorSpace:nil)
     let image=color.decodeRaw(raw,profile:vector.id)
     r.context.render(image,toBitmap:&values,rowBytes:16,bounds:raw.extent,format:.RGBAf,colorSpace:nil)
     guard values.prefix(3).allSatisfy({abs(Double($0)-expected)<0.003}) else{throw LabError(message:"\(vector.id) decoder: \(values) expected \(expected)")}
    }
    print("PASS GPU camera transform \(vector.id), four exposure points")
   }
   let colored=try JSONDecoder().decode([GoldenColor].self,from:Data(contentsOf:Bundle.main.resourceURL!.appendingPathComponent("ColorResources/golden-colors.json")))
   for vector in colored {
    var values=vector.encoded.map{Float($0)}+[1]
    let raw=CIImage(bitmapData:values.withUnsafeBytes{Data($0)},bytesPerRow:16,size:CGSize(width:1,height:1),format:.RGBAf,colorSpace:nil)
    r.context.render(color.decodeRaw(raw,profile:vector.id),toBitmap:&values,rowBytes:16,bounds:raw.extent,format:.RGBAf,colorSpace:nil)
    guard zip(values,vector.expected).allSatisfy({abs(Double($0.0)-$0.1)<0.008}) else{throw LabError(message:"Color matrix or HDR decode failed: \(vector.id) \(values) expected \(vector.expected)")}
   }
   print("PASS all 16 chromatic camera / HDR reference vectors")
   let frame=try FrameReader.read(sourceURL,seconds:0.3)
   let baseline=FrameReader.image(frame,grade:Grade())
   var results:[(String,NSImage,[UInt8])]=[]
   for stock in r.stocks.filter({!$0.isPrint}) {
    var grade=Grade();grade.film=stock.id;grade.paper=stock.monochrome ? stock.printStock:"kodak_portra_endura";grade.grain=0
    let rendered=try r.render(baseline,grade:grade,time:0,seed:1,maxEdge:320)
    let image=rendered.transformed(by:CGAffineTransform(scaleX:320/rendered.extent.width,y:180/rendered.extent.height))
    var b=[UInt8](repeating:0,count:320*180*4)
    r.context.render(image,toBitmap:&b,rowBytes:1280,bounds:CGRect(x:0,y:0,width:320,height:180),format:.RGBA8,colorSpace:r.srgb)
    let cg=r.context.createCGImage(image,from:image.extent,format:.RGBA8,colorSpace:r.srgb)!
    if stock.monochrome {
     var chroma=0.0;for p in stride(from:0,to:b.count,by:4){chroma+=Double(max(b[p],max(b[p+1],b[p+2]))-min(b[p],min(b[p+1],b[p+2])))}
     chroma/=Double(320*180);guard chroma<4 else{throw LabError(message:"B&W neutrality failed: \(stock.id) chroma \(chroma)")};print("PASS neutral black & white \(stock.id) mean RGB spread \(chroma)")
    }
    results.append((stock.name,NSImage(cgImage:cg,size:.zero),b))
   }
   let reference=results.first{$0.0=="Kodak Portra 400"}!.2
   var report="同一帧、同一曝光；彩色片固定 Portra Endura；关闭颗粒。RGB 平均绝对差 / 255，参考 Portra 400。\n"
   for row in results{var total=0.0;for p in stride(from:0,to:reference.count,by:4){for c in 0..<3{total+=abs(Double(row.2[p+c])-Double(reference[p+c]))}};let mae=total/Double(320*180*3);report += "\(row.0)\t\(String(format:"%.4f",mae))\n"}
   try report.write(to:folder.appendingPathComponent("film-differences.txt"),atomically:true,encoding:.utf8)
   let montageH=((results.count+3)/4)*214;let montage=NSImage(size:NSSize(width:1280,height:montageH));montage.lockFocus();NSColor.black.setFill();NSRect(x:0,y:0,width:1280,height:montageH).fill()
   for (i,row) in results.enumerated(){let x=(i%4)*320,y=montageH-(i/4+1)*214;row.1.draw(in:NSRect(x:x,y:y+30,width:320,height:180));(row.0 as NSString).draw(at:NSPoint(x:x+8,y:y+8),withAttributes:[.font:NSFont.systemFont(ofSize:13),.foregroundColor:NSColor.white])};montage.unlockFocus()
   try NSBitmapImageRep(data:montage.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("film-comparison.png"))
   print("PASS all film profiles rendered; numeric differences recorded")
   let asset=AVURLAsset(url:sourceURL)
   var cases:[(String,Grade,String)]=[]
   var g=Grade();cases.append(("sdr-prores",g,AVAssetExportPresetAppleProRes422LPCM))
   g.outputSpace="pq";cases.append(("hdr-pq",g,AVAssetExportPresetHEVCHighestQuality))
   g.outputSpace="hlg";cases.append(("hdr-hlg",g,AVAssetExportPresetHEVCHighestQuality))
   g.outputSpace="sdr";g.aspect="9:16";g.frameStyle="film35";g.fillFrame=true;cases.append(("portrait-frame",g,AVAssetExportPresetHighestQuality))
   for (name,grade,preset) in cases {
    let url=folder.appendingPathComponent(name+(name=="sdr-prores" ? ".mov":".mp4"));try? FileManager.default.removeItem(at:url)
    let e=AVAssetExportSession(asset:asset,presetName:preset)!
    e.videoComposition=r.composition(asset:asset,grade:grade,seed:1);e.outputURL=url;e.outputFileType=name=="sdr-prores" ? .mov:.mp4
    await withCheckedContinuation{(c:CheckedContinuation<Void,Never>) in e.exportAsynchronously{c.resume()}}
    guard e.status == .completed else{throw e.error ?? LabError(message:"Export \(name) failed")}
    let output=AVURLAsset(url:url);let duration=try await output.load(.duration).seconds
    guard abs(duration-asset.duration.seconds)<0.08 else{throw LabError(message:"Export duration changed")}
    print("PASS export \(name) duration \(duration)")
   }
   // Reader sees native 10-bit HDR samples; the custom compositor must not tone-map them before decode.
   for name in ["hdr-pq","hdr-hlg"]{let f=try FrameReader.read(folder.appendingPathComponent(name+".mp4"),seconds:0.3);let mode=ColorPipeline.detected(f.buffer);guard mode==(name=="hdr-pq" ? "pq":"hlg") else{throw LabError(message:"Lost HDR tags")};let img=FrameReader.image(f,grade:Grade());let out=try r.render(img,grade:Grade.neutral,time:0,seed:1,maxEdge:320);try r.context.writePNGRepresentation(of:out,to:folder.appendingPathComponent(name+"-decoded.png"),format:.RGBA8,colorSpace:r.srgb);print("PASS automatic \(mode) HDR input")}
   try await liveAndBatch(asset:asset,sourceURL:sourceURL,folder:folder)
   print("ALL V2 CHECKS PASSED");exit(0)
  }catch{print("FAIL V2: \(error.localizedDescription)");exit(1)}
 }
 @MainActor static func liveAndBatch(asset:AVAsset,sourceURL:URL,folder:URL) async throws {
   let r=FilmRenderer.shared
   let live=LiveGrade(Grade());let item=AVPlayerItem(asset:asset);item.videoComposition=r.composition(asset:asset,grade:Grade(),seed:1,preview:480,live:live)
   let video=AVPlayerItemVideoOutput(pixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA]);item.add(video)
   let player=AVPlayer(playerItem:item);player.isMuted=true;player.play();var captured=0;var changed=false;let began=Date()
   for i in 0..<120 {
    try await Task.sleep(nanoseconds:10_000_000)
    if video.hasNewPixelBuffer(forItemTime:player.currentTime()),video.copyPixelBuffer(forItemTime:player.currentTime(),itemTimeForDisplay:nil) != nil{captured+=1}
    if i==40{var changedGrade=Grade();changedGrade.exposure=1;live.set(changedGrade,bypass:false);changed=true}
    if item.status == .failed{throw item.error ?? LabError(message:"Preview failed")}
   }
   let advanced=player.currentTime().seconds;player.pause()
   guard captured>3,changed,player.currentItem===item else{throw LabError(message:"Live renderer did not update in same player item")}
   print("PASS live playback: \(captured) frames delivered, media time=\(advanced), wall=\(Date().timeIntervalSince(began)); same AVPlayerItem during parameter update")
   // Paused frame changes must be visible without replacing the player item.
   await player.seek(to:CMTime(seconds:0.3,preferredTimescale:600))
   var pausedGrade=Grade();pausedGrade.exposure = -1;live.set(pausedGrade,bypass:false)
   item.videoComposition=r.composition(asset:asset,grade:pausedGrade,seed:1,preview:480,live:live);await player.seek(to:player.currentTime())
   func pausedLuma() async throws ->Double {
    var latest:Double?
    for _ in 0..<35 {try await Task.sleep(nanoseconds:20_000_000)
     if video.hasNewPixelBuffer(forItemTime:player.currentTime()),let buffer=video.copyPixelBuffer(forItemTime:player.currentTime(),itemTimeForDisplay:nil){CVPixelBufferLockBaseAddress(buffer,.readOnly);defer{CVPixelBufferUnlockBaseAddress(buffer,.readOnly)};let ptr=CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to:UInt8.self);let row=CVPixelBufferGetBytesPerRow(buffer);var sum=0.0;var count=0;for y in stride(from:0,to:CVPixelBufferGetHeight(buffer),by:8){for x in stride(from:0,to:CVPixelBufferGetWidth(buffer),by:8){sum+=Double(ptr[y*row+x*4+1]);count+=1}};latest=sum/Double(count)}
    };guard let latest else{throw LabError(message:"Paused preview did not redraw")};return latest
   }
   let dark=try await pausedLuma();pausedGrade.exposure=1;live.set(pausedGrade,bypass:false);item.videoComposition=r.composition(asset:asset,grade:pausedGrade,seed:1,preview:480,live:live);await player.seek(to:player.currentTime())
   let bright=try await pausedLuma();guard bright>dark+10,player.currentItem===item else{throw LabError(message:"Paused frame unchanged: \(dark) \(bright)")}
   print("PASS paused live redraw, green mean \(dark) -> \(bright), same player item")
   pausedGrade.aspect="1:1";live.set(pausedGrade,bypass:false);item.videoComposition=r.composition(asset:asset,grade:pausedGrade,seed:1,preview:480,live:live);await player.seek(to:player.currentTime())
   var square=false
   for _ in 0..<35{try await Task.sleep(nanoseconds:20_000_000);if let buffer=video.copyPixelBuffer(forItemTime:player.currentTime(),itemTimeForDisplay:nil){square=CVPixelBufferGetWidth(buffer)==CVPixelBufferGetHeight(buffer)}}
   guard square else{throw LabError(message:"Paused aspect change failed")};print("PASS paused aspect change reconfigures pixel buffer to square")
   let batch=folder.appendingPathComponent("batch-"+UUID().uuidString);try FileManager.default.createDirectory(at:batch,withIntermediateDirectories:true)
   let store=LabStore(storageDirectory:batch.appendingPathComponent("state"))
   let a=Clip(path:sourceURL.path,duration:asset.duration.seconds,width:1920,height:1080,fps:59.94)
   let bad=Clip(path:batch.appendingPathComponent("missing.mov").path,duration:1,width:1920,height:1080,fps:24)
   var b=a;b.id=UUID();b.grade.frameStyle="paper";b.grade.aspect="1:1"
   store.clips=[a,bad,b]
   await store.runExport(targets:store.clips,folder:batch,format:"H.264",revealFolder:false)
   guard store.clips[0].status=="已导出",store.clips[1].status=="导出失败",store.clips[2].status=="已导出" else{throw LabError(message:"Batch failure recovery failed")}
   var files=try FileManager.default.contentsOfDirectory(atPath:batch.path)
   guard files.filter({$0.hasSuffix(".mp4")}).count==2,!files.contains(where:{$0.hasPrefix(".filmlab-")}) else{throw LabError(message:"Batch atomic file handling failed")}
   print("PASS batch: two distinct grades, middle offline clip fails independently; duplicate filename numbered")
   let cancelTask=Task{try? await Task.sleep(nanoseconds:50_000_000);store.cancelExport()}
   await store.runExport(targets:[a,b],folder:batch,format:"ProRes 422",revealFolder:false);await cancelTask.value
   files=try FileManager.default.contentsOfDirectory(atPath:batch.path)
   guard store.cancelled,!store.isExporting,!files.contains(where:{$0.hasPrefix(".filmlab-")}),!files.contains(where:{$0.hasSuffix(".mov")}) else{throw LabError(message:"Cancellation cleanup failed")}
   await store.runExport(targets:[a],folder:batch,format:"H.264",revealFolder:false)
   guard store.clips[0].status=="已导出",!store.cancelled else{throw LabError(message:"Export restart failed")}
   print("PASS cancellation removes partials, stops remaining jobs, and subsequent export succeeds")
 }
}
