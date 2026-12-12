import Foundation
import AVFoundation
import AppKit
import CoreImage

/// Background cards share the display renderer, so only issue one at a time.
/// Demand comes from the visible SwiftUI cells, not the size of the catalog.
@MainActor final class PreviewQueue {
 var isPaper=false
 var visible=[String]()
 var generation=0
 var foregroundUntil=0.0
 var sourceID:UUID?
 var sampleTime=0.0
 var pendingEdit:Task<Void,Never>?
 var failed=Set<String>()
 var preparedGrade:Grade?
 var preparedPair=false
}

extension LabStore {
 func cancelPreviewWork(resetLibrary:Bool=false) {
  revision &+= 1
  precisionTask?.cancel();precisionTask=nil
  seekRevision &+= 1
  seekGoal=nil;seeking=false;refreshWanted=false
  assetTask?.cancel();assetTask=nil
  redrawTask?.cancel();redrawTask=nil
  compositionTask?.cancel();scopeTask?.cancel()
  stopStockPreview()
  previewQueue.pendingEdit?.cancel();previewQueue.pendingEdit=nil
  previewQueue.sourceID=nil;previewQueue.preparedGrade=nil
  rawFrame=nil;rawFrameID=nil;paperThumbs=[:];filmThumbs=[:]
  live=LiveGrade(grade)
  if resetLibrary{libraryJobs.removeAll()}
 }
 func previewActivityChanged(){
  if isPlaying || isExporting{
   stopStockPreview()
   compositionTask?.cancel();scopeTask?.cancel()
   if isExporting{rawFrame=nil;rawFrameID=nil}
  }else{
   drainThumbnailQueue()
   continueStockPreview()
   scheduleScope()
  }
 }
 func stopStockPreview(){
  previewQueue.generation &+= 1
  thumbnailTask?.cancel();thumbnailTask=nil
  if buildingThumbs{buildingThumbs=false}
 }
 func setStockPreviewShelf(isPaper:Bool){
  guard previewQueue.isPaper != isPaper else{return}
  stopStockPreview()
  previewQueue.isPaper=isPaper
  continueStockPreview()
 }
 func prioritizeStockPreview(_ id:String){
  if !previewQueue.visible.contains(id){previewQueue.visible.append(id)}
  continueStockPreview()
 }
 func deprioritizeStockPreview(_ id:String){
  previewQueue.visible.removeAll{$0==id}
 }
 // The button deliberately re-samples at the playhead. All cards then share
 // that same decoded frame, including those first seen after scrolling.
 func prepareFilmThumbnails(){
  stopStockPreview()
  previewQueue.pendingEdit?.cancel();previewQueue.pendingEdit=nil
  guard let clip=activeClip,!clip.offline else{return}
  let same=previewQueue.sourceID==clip.id && abs(previewQueue.sampleTime-currentTime)<0.00001
  if !same{rawFrame=nil;rawFrameID=nil}
  previewQueue.sourceID=clip.id;previewQueue.sampleTime=currentTime
  previewQueue.preparedGrade=grade;previewQueue.preparedPair=pairPaper
  filmThumbs=[:];paperThumbs=[:];previewQueue.failed.removeAll()
  continueStockPreview()
 }
 func invalidateStockPreviews(){
  previewQueue.pendingEdit?.cancel()
  // Do not queue work for each intermediate slider value.
  previewQueue.pendingEdit=Task{[weak self] in
   do{try await Task.sleep(nanoseconds:260_000_000)}catch{return}
   guard let self,!Task.isCancelled else{return}
   self.previewQueue.pendingEdit=nil
   var equivalent=self.previewQueue.preparedGrade
   // A film card supplies its own stock and engine toggle. Selecting just
   // that stock leaves the rest of the comparison sheet current.
   if !self.previewQueue.isPaper && equivalent?.paper==self.grade.paper{
    equivalent?.film=self.grade.film
    equivalent?.filmEnabled=self.grade.filmEnabled
   }
   let filmChanged=self.previewQueue.preparedGrade?.film != self.grade.film
   if equivalent != self.grade || self.previewQueue.preparedPair != self.pairPaper{
    self.stopStockPreview()
    self.previewQueue.preparedGrade=self.grade;self.previewQueue.preparedPair=self.pairPaper
    self.filmThumbs=[:];self.paperThumbs=[:];self.previewQueue.failed.removeAll()
   }else if filmChanged{
    self.paperThumbs=[:]
    self.previewQueue.preparedGrade=self.grade
   }
   self.continueStockPreview()
  }
 }
 private func nextStock() -> FilmStock? {
  let q=previewQueue
  guard let g=q.preparedGrade,!q.visible.isEmpty else{return nil}
  let film=renderer.stocks.first{$0.id==g.film}
  if q.isPaper && film?.positive==true{return nil}
  for id in q.visible where !q.failed.contains(id) {
   guard (q.isPaper ? paperThumbs[id]:filmThumbs[id])==nil,
         let candidate=renderer.stocks.first(where:{$0.isPrint==q.isPaper && $0.id==id}) else{continue}
   if q.isPaper && film?.monochrome != candidate.monochrome{continue}
   return candidate
  }
  return nil
 }
 private func continueStockPreview(){
  let q=previewQueue
  guard !isPlaying,!isExporting,thumbnailTask==nil,q.pendingEdit==nil,
        let clip=activeClip,clip.duration>0,clip.id==q.sourceID,
        let g=q.preparedGrade,nextStock() != nil else{return}
  let token=q.generation,project=currentProjectID,time=q.sampleTime
  let paperShelf=q.isPaper,pair=q.preparedPair,renderer=renderer
  let existing=rawFrameID==clip.id ? rawFrame:nil
  buildingThumbs=true
  thumbnailTask=Task{[weak self] in
   defer{
    if let self,self.previewQueue.generation==token{
     self.thumbnailTask=nil;self.buildingThumbs=false
    }
   }
   do {
    try await Task.sleep(nanoseconds:115_000_000)
    let frame:RawFrame
    if let existing{frame=existing}else{
     frame=try await Task.detached(priority:.utility){try FrameReader.read(clip.url,seconds:time)}.value
    }
    try Task.checkCancellation()
    guard let self,self.currentProjectID==project,self.active==clip.id,self.previewQueue.generation==token else{return}
    self.rawFrame=frame;self.rawFrameID=clip.id
    while !Task.isCancelled,self.previewQueue.generation==token,!self.isPlaying,!self.isExporting,
          self.previewQueue.pendingEdit==nil,let stock=self.nextStock(){
     if ProcessInfo.processInfo.systemUptime<self.previewQueue.foregroundUntil || self.seeking {
      try await Task.sleep(nanoseconds:55_000_000);continue
     }
     var look=g
     look.filmEnabled=true
     if paperShelf {
      look.paper=stock.id;if look.advanced.printMode=="scan"{look.advanced.printMode="paper"}
     }else{
      look.film=stock.id
      let paper=renderer.stocks.first{$0.id==look.paper}
      if pair || paper?.monochrome != stock.monochrome{look.paper=stock.printStock}
     }
     let card=look
     do{
      let image=try await Task.detached(priority:.utility){ () throws -> CGImage in
       try autoreleasepool {
        let source=FrameReader.image(frame,grade:card)
        let result=try renderer.render(source,grade:card,time:frame.seconds,seed:clipSeed(clip.id),maxEdge:240)
        let scale=240/max(result.extent.width,result.extent.height)
        let small=ColorPipeline.shared.monitor(result,grade:card).transformed(by:CGAffineTransform(scaleX:scale,y:scale))
        guard let image=renderer.context.createCGImage(small,from:small.extent,format:.RGBA8,colorSpace:renderer.srgb) else{throw LabError(message:"无法生成材料预览")}
        return image
       }
      }.value
      try Task.checkCancellation()
      guard self.previewQueue.generation==token,self.active==clip.id,self.currentProjectID==project else{return}
      let thumb=NSImage(cgImage:image,size:.zero)
      if paperShelf{self.paperThumbs[stock.id]=thumb}else{self.filmThumbs[stock.id]=thumb}
     }catch{
      try Task.checkCancellation()
      self.previewQueue.failed.insert(stock.id)
      self.message="\(stock.name) 预览失败 · \(error.localizedDescription)"
     }
     await Task.yield()
    }
   }catch{
    guard let self,!Task.isCancelled,self.currentProjectID==project,self.previewQueue.generation==token else{return}
    self.message="材料预览 · \(error.localizedDescription)"
   }
  }
 }
}
