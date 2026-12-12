import Foundation
import AVFoundation

enum VerificationV8 {
 static func run() async {
  do {
   let args=CommandLine.arguments
   guard args.count>=4 else{throw LabError(message:"--verify-v8 output-directory media...")}
   let folder=URL(fileURLWithPath:args[2],isDirectory:true)
   try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
   var media=[ExchangeMedia]()
   for path in args.dropFirst(3){media.append(try await ExchangeMedia.read(URL(fileURLWithPath:path)))}
   let output=folder.appendingPathComponent("剪映_素材排列.fcpxml")
   try ExchangeXML.fcpxml(media,to:output)
   let doc=try ExchangeXML.document(String(contentsOf:output,encoding:.utf8))
   let sequence=try doc.nodes(forXPath:"/fcpxml/library/event/project/sequence").first as? XMLElement
   guard let sequence else{throw LabError(message:"Missing project sequence")}
   let clips=try sequence.nodes(forXPath:"spine/asset-clip")
   guard clips.count==media.count else{throw LabError(message:"Missing timeline clips")}
   var end=CMTime.zero
   for (i,node) in clips.enumerated(){
    guard let clip=node as? XMLElement else{throw LabError(message:"Invalid clip")}
    let offset=try ExchangeXML.parseTime(clip.attribute(forName:"offset")!.stringValue!)
    let duration=try ExchangeXML.parseTime(clip.attribute(forName:"duration")!.stringValue!)
    let start=try ExchangeXML.parseTime(clip.attribute(forName:"start")!.stringValue!)
    guard CMTimeCompare(offset,end)==0,CMTimeCompare(start,media[i].start)==0,clip.attribute(forName:"ref")?.stringValue=="a\(i+1)" else{throw LabError(message:"Broken timing or resource reference")}
    end=CMTimeAdd(end,duration)
   }
   let total=media.reduce(0.0){$0+$1.duration.seconds}
   guard abs(end.seconds-total)<=media[0].frameDuration.seconds/2+0.000001 else{throw LabError(message:"Cumulative frame drift")}
   var rejected=false
   do{try ExchangeXML.fcpxml([],to:folder.appendingPathComponent("empty.fcpxml"))}catch{rejected=true}
   guard rejected else{throw LabError(message:"Empty project was accepted")}
   print("PASS FCPXML project: \(clips.count) clips, \(end.seconds)s, contiguous frame grid, source timecode, empty input rejected")
   exit(0)
  }catch{print("FAIL \(error)");exit(1)}
 }
}
