import Foundation
import AVFoundation
import CoreImage

// Invoked explicitly with --verify-preview <video> <output-folder>. This
// always uses an isolated project directory and the same renderer as playback.
@MainActor enum PreviewVerification {
 static func check(_ condition:Bool,_ label:String)throws {
  guard condition else{throw LabError(message:label)}
  print("PASS "+label);fflush(stdout)
 }
 static func waitFor(_ label:String,_ ready:()->Bool) async throws {
  for _ in 0..<500{
   if ready(){return}
   try await Task.sleep(nanoseconds:20_000_000)
  }
  throw LabError(message:"Timeout: "+label)
 }
 static func run()async {
  do{
   let args=CommandLine.arguments
   guard let i=args.firstIndex(of:"--verify-preview"),args.count>i+2 else{throw LabError(message:"--verify-preview <video> <folder>")}
   let url=URL(fileURLWithPath:args[i+1]),folder=URL(fileURLWithPath:args[i+2],isDirectory:true)
   let store=LabStore(storageDirectory:folder.appendingPathComponent(UUID().uuidString))
   let source=try await ExchangeMedia.read(url),r=store.renderer
   let frame=try FrameReader.read(url,seconds:min(0.3,source.seconds*0.2))
   let raw=FrameReader.image(frame,grade:Grade()),cache=PreviewFilmCache()
   let seed:UInt64=8877
   func sample(_ grade:Grade,_ cache:PreviewFilmCache?)throws->Data{
    try autoreleasepool{
     let image=try r.render(raw,grade:grade,time:frame.seconds,seed:seed,maxEdge:960,previewCache:cache)
     let e=image.extent
     let scaled=image.transformed(by:CGAffineTransform(scaleX:256/e.width,y:144/e.height))
     var bytes=Data(count:256*144*4)
     bytes.withUnsafeMutableBytes{r.context.render(scaled,toBitmap:$0.baseAddress!,rowBytes:256*4,bounds:CGRect(x:0,y:0,width:256,height:144),format:.RGBA8,colorSpace:r.srgb)}
     return bytes
    }
   }
   let base=Grade()
   // Core Image can switch shader variants while warming up. On a cold
   // device the input RGBAf pixels themselves can differ on the first draw.
   // Report and bound that transient separately, then require exact equality
   // on an independent cache population, cache hit, and fresh render.
   func verifyPixels(_ cached:Data,_ grade:Grade,_ label:String)throws{
    let fresh=try sample(grade,nil)
    if cached != fresh{
     let deltas=zip(cached,fresh).map{abs(Int($0)-Int($1))}
     let peak=deltas.max() ?? 0,count=deltas.filter{$0>0}.count
     print("DIAG \(label) first comparison: \(count)/\(deltas.count) channels differ, peak \(peak) of 255")
     try check(peak<=1 && count*100<deltas.count,"first draw differs by at most one code in less than 1% of channels")
     let independent=PreviewFilmCache()
     var before=grade;before.exposure=0
     _=try sample(before,independent)
     let repeatHit=try sample(grade,independent)
     let repeatFresh=try sample(grade,nil)
     try check(repeatHit==repeatFresh,label+" after warm-up (byte-exact)")
    }else{try check(true,label+" (byte-exact)")}
   }
   let original=try sample(base,cache)
   guard let first=cache.last?.image else{throw LabError(message:"No cached film layer")}
   var edited=base;edited.exposure=1
   let warm=try sample(edited,cache)
   try check(cache.last?.image === first && original != warm,"post-print edit reuses film layer and changes rendered pixels")
   try verifyPixels(warm,edited,"cached and uncached frames have identical 8-bit sample pixels")
   var changed=edited;changed.temperature=4300
   let wb=try sample(changed,cache)
   try check(cache.last?.image !== first && wb != warm,"input white balance invalidates film cache")
   try verifyPixels(wb,changed,"new balance matches uncached output")
   func time(_ cache:PreviewFilmCache?)throws->Double{
    let start=ProcessInfo.processInfo.systemUptime
    for n in 0..<12{var g=changed;g.exposure=Double(n)/10;_ = try sample(g,cache)}
    return (ProcessInfo.processInfo.systemUptime-start)*1000/12
   }
   let cached=try time(cache),uncached=try time(nil)
   print(String(format:"BENCH 12 exposure edits on the same sampled frame (max edge 960 px), mean cached %.2f ms, uncached %.2f ms. Excludes UI and playback.",cached,uncached))
   let a=Clip(path:url.path,duration:source.seconds,width:source.width,height:source.height,fps:1/source.frameDuration.seconds)
   var b=a;b.id=UUID();b.grade.paper="legacy_paper"
   var c=a;c.id=UUID();c.grade.exposure = -0.4
   store.clips=[a,b,c];store.activate(a.id);store.compare=true;store.bypass=true
   store.activate(b.id)
   try check(!store.bypass && !store.compare && store.grade==b.grade,"activating another clip clears comparison without modifying the stored paper")
   store.activate(a.id);store.selected=[b.id,c.id];store.syncSelected()
   store.activate(b.id);store.change(edited);store.undoSync()
   try check(store.clips[1].grade==edited && store.clips[2].grade==c.grade,"undo sync preserves later edits and restores unchanged clips")
   try await waitFor("active player"){store.player.currentItem?.status == .readyToPlay}
   store.player.isMuted=true
   let activeItem=store.player.currentItem
   store.togglePlayback()
   try await waitFor("adaptive playback"){store.player.currentTime().seconds>0.2 && store.isPlaying && store.player.currentItem?.videoComposition?.renderSize==FrameLayout.size(source:CGSize(width:source.width,height:source.height),grade:store.grade,maxEdge:480)}
   store.togglePlayback()
   try await waitFor("paused precision"){!store.isPlaying && store.player.currentItem?.videoComposition?.renderSize==FrameLayout.size(source:CGSize(width:source.width,height:source.height),grade:store.grade,maxEdge:960)}
   try check(store.player.currentItem === activeItem,"adaptive play/pause preserves player item and restores precision")
   for n in 1...35{store.seek(source.seconds*Double(n)/50)}
   try await waitFor("last seek"){!store.seeking && !store.refreshWanted}
   try check(abs(store.player.currentTime().seconds-source.seconds*0.7)<0.05,"35 scrub requests settle at the final position")
   let ids=Array(r.stocks.filter{!$0.isPrint && !$0.monochrome && !$0.positive}.prefix(2).map(\.id))
   guard ids.count==2 else{throw LabError(message:"Insufficient film profiles")}
   store.prepareFilmThumbnails()
   for id in ids{store.prioritizeStockPreview(id)}
   try await waitFor("visible films"){store.filmThumbs.count==2 && !store.buildingThumbs}
   try check(Set(store.filmThumbs.keys)==Set(ids),"only requested films rendered")
   store.setStockPreviewShelf(isPaper:true)
   store.prioritizeStockPreview(base.paper)
   try await waitFor("paper preview"){store.paperThumbs[base.paper] != nil}
   try check(store.paperThumbs.count==1,"paper shelf renders the requested paper on the current film")
   store.activate(a.id);store.activate(c.id)
   try await waitFor("latest clip"){store.rawFrameID==c.id && store.player.currentItem?.status == .readyToPlay}
   try check(store.grade==c.grade && store.rawFrameID==c.id,"rapid clip changes deliver the latest clip's state")
   store.cancelPreviewWork();store.saveTask?.cancel();store.player.replaceCurrentItem(with:nil)
   print("PREVIEW PASS");exit(0)
  }catch{print("PREVIEW FAIL: \(error.localizedDescription)");exit(1)}
 }
}
