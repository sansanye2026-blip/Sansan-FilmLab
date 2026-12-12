import Foundation
import AVFoundation

// Only adjusts the video presentation range of a freshly encoded staging file.
// Packet bytes, B-frame composition offsets and all audio edits remain untouched.
// QuickTime tkhd duration is the sum of elst durations in the movie timescale.
enum MovieTimingRepair {
 private struct Atom {let start:Int;let payload:Int;let end:Int;let kind:String}
 private static func number(_ data:Data,_ offset:Int,_ count:Int)throws->UInt64 {
  guard offset>=0,count>0,count<=8,offset+count<=data.count else{throw LabError(message:"容器时间字段越界")}
  return data[offset..<offset+count].reduce(UInt64(0)){($0<<8)|UInt64($1)}
 }
 private static func atoms(_ data:Data,_ range:Range<Int>)throws->[Atom] {
  var result=[Atom](),offset=range.lowerBound
  while offset+8<=range.upperBound {
   var length=try number(data,offset,4);var header=8
   if length==1{length=try number(data,offset+8,8);header=16}
   if length==0{length=UInt64(range.upperBound-offset)}
   guard length>=header,length<=range.upperBound-offset else{throw LabError(message:"损坏的媒体容器结构")}
   result.append(Atom(start:offset,payload:offset+header,end:offset+Int(length),kind:String(decoding:data[offset+4..<offset+8],as:UTF8.self)));offset+=Int(length)
  }
  return result
 }
 private static func set(_ data:inout Data,_ offset:Int,_ count:Int,_ value:UInt64)throws {
  guard count==8 || value<=UInt64(UInt32.max),offset+count<=data.count else{throw LabError(message:"视频结束时间超过容器字段范围")}
  for i in 0..<count{data[offset+i]=UInt8(truncatingIfNeeded:value >> ((count-1-i)*8))}
 }
 static func trimVideoEnd(_ url:URL,to end:CMTime)throws {
  let handle=try FileHandle(forUpdating:url);defer{try? handle.close()}
  let fileEnd=try handle.seekToEnd();var position:UInt64=0,moovOffset:UInt64=0,moov:Data?
  while position+8<=fileEnd {
   try handle.seek(toOffset:position);let head=try handle.read(upToCount:16) ?? Data()
   var size=try number(head,0,4);let kind=String(decoding:head[4..<8],as:UTF8.self)
   if size==1{size=try number(head,8,8)};if size==0{size=fileEnd-position}
   guard size>=8,size<=fileEnd-position else{throw LabError(message:"无法读取媒体容器")}
   if kind=="moov"{guard size<=128*1024*1024 else{throw LabError(message:"媒体索引过大，未修改文件")};try handle.seek(toOffset:position);moov=try handle.read(upToCount:Int(size));moovOffset=position;break};position+=size
  }
  guard var data=moov,let root=try atoms(data,0..<data.count).first else{throw LabError(message:"媒体缺少 moov 索引")}
  let children=try atoms(data,root.payload..<root.end)
  guard let mvhd=children.first(where:{$0.kind=="mvhd"}) else{throw LabError(message:"媒体缺少 movie header")}
  let mvVersion=try number(data,mvhd.payload,1);guard mvVersion<=1 else{throw LabError(message:"不支持的 movie header 版本")}
  let scale=try number(data,mvhd.payload+(mvVersion==1 ? 20:12),4)
  guard scale>0,scale<=Int32.max,end.isNumeric,end.seconds>0 else{throw LabError(message:"视频时间基无效")}
  let ticks=CMTimeConvertScale(end,timescale:Int32(scale),method:.roundHalfAwayFromZero).value
  guard ticks>0 else{throw LabError(message:"视频结束时间无效")}
  var changes=0
  for track in children where track.kind=="trak" {
   let tc=try atoms(data,track.payload..<track.end)
   guard let mdia=tc.first(where:{$0.kind=="mdia"}),let hdlr=try atoms(data,mdia.payload..<mdia.end).first(where:{$0.kind=="hdlr"}),hdlr.payload+12<=hdlr.end else{continue}
   guard String(decoding:data[hdlr.payload+8..<hdlr.payload+12],as:UTF8.self)=="vide" else{continue}
   guard let tkhd=tc.first(where:{$0.kind=="tkhd"}),let edts=tc.first(where:{$0.kind=="edts"}),let elst=try atoms(data,edts.payload..<edts.end).first(where:{$0.kind=="elst"}) else{throw LabError(message:"输出视频缺少可安全修复的 edit list")}
   let version=try number(data,elst.payload,1),tkVersion=try number(data,tkhd.payload,1)
   guard version<=1,tkVersion<=1 else{throw LabError(message:"不支持的轨道时间版本")}
   let count=try number(data,elst.payload+4,4),width=version==1 ? 8:4,stride=version==1 ? 20:12
   guard count>0,count<=1000,elst.payload+8+Int(count)*stride<=elst.end else{throw LabError(message:"无效的视频 edit list")}
   var preceding:UInt64=0
   for i in 0..<Int(count)-1{preceding+=try number(data,elst.payload+8+i*stride,width)}
   let last=elst.payload+8+(Int(count)-1)*stride,old=try number(data,last,width)
   let mediaTime=try number(data,last+width,width),rate=try number(data,last+width*2,4)
   guard rate==0x10000,mediaTime != (width==8 ? UInt64.max:UInt64(UInt32.max)),UInt64(ticks)>preceding,UInt64(ticks)<=preceding+old else{throw LabError(message:"输出视频 edit list 不适合尾帧修复")}
   try set(&data,last,width,UInt64(ticks)-preceding)
   try set(&data,tkhd.payload+(tkVersion==1 ? 28:20),tkVersion==1 ? 8:4,UInt64(ticks));changes+=1
  }
  guard changes==1 else{throw LabError(message:"只支持单视频轨道的尾帧修复")}
  try handle.seek(toOffset:moovOffset);try handle.write(contentsOf:data);try handle.synchronize()
 }
}
