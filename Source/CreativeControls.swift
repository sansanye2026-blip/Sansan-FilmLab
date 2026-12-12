import Foundation
import CoreImage

struct CurvePoint:Codable,Equatable,Identifiable {
 var id=UUID();var x:Double;var y:Double
}
struct FreeCurves:Codable,Equatable {
 var enabled=false
 var channels:[[CurvePoint]]=(0..<5).map{i in (0..<2).map{j in CurvePoint(id:UUID(uuidString:String(format:"00000000-0000-0000-0000-%012d",i*2+j+1))!,x:Double(j),y:Double(j))}}
 static let names=["RGB","明度","R","G","B"]
 func validate()throws {
  guard channels.count==5 else{throw LabError(message:"曲线通道数量无效")}
  for p in channels {
   guard (2...64).contains(p.count),p.first?.x==0,p.last?.x==1,Set(p.map{ $0.id }).count==p.count,p.allSatisfy({$0.x.isFinite && $0.y.isFinite && (0...1).contains($0.x) && (0...1).contains($0.y)}),zip(p,p.dropFirst()).allSatisfy({$0.1.x-$0.0.x>=0.0001}) else{throw LabError(message:"曲线点必须按横坐标递增，且位于0–1之间")}
  }
 }
 static func evaluate(_ p:[CurvePoint],_ x:Double)->Double { FilmCurveSpline(p).at(x) }
}
// Validate both scene and print curves at the decoding boundary, before the
// inspector can address channels or build a Metal texture.
extension FreeCurves {
 init(from decoder:Decoder)throws {
  let c=try decoder.container(keyedBy:CodingKeys.self)
  enabled=try c.decode(Bool.self,forKey:.enabled)
  channels=try c.decode([[CurvePoint]].self,forKey:.channels)
  try validate()
 }
}

// A single preparation of shape-preserving Hermite slopes per edited channel.
// The curve canvas, the pre-film EV table and post-print 4096 samples share it.
struct FilmCurveSpline {
 private let points:[CurvePoint]
 private let slopes:[Double]
 init(_ p:[CurvePoint]){
  points=p
  guard p.count>=2 else{slopes=[];return}
  let n=p.count
  var h=[Double](repeating:0,count:n-1)
  var d=h
  for i in 0..<(n-1) {
   h[i]=p[i+1].x-p[i].x
   d[i]=(p[i+1].y-p[i].y)/h[i]
  }
  var m=[Double](repeating:0,count:n)
  m[0]=d[0];m[n-1]=d[n-2]
  for i in 1..<(n-1) where d[i-1]*d[i]>0 {
   let w1=2*h[i]+h[i-1],w2=h[i]+2*h[i-1]
   m[i]=(w1+w2)/(w1/d[i-1]+w2/d[i])
  }
  slopes=m
 }
 func at(_ x:Double)->Double {
  let p=points,n=p.count
  guard n>=2 else{return x}
  if x<=0{return x+p[0].y};if x>=1{return x+p[n-1].y-1}
  var i=0,upper=n-1
  while upper-i>1 {
   let middle=(i+upper)/2
   if x<=p[middle].x {upper=middle}else{i=middle}
  }
  let h=p[i+1].x-p[i].x,t=(x-p[i].x)/h,t2=t*t,t3=t2*t
  return (2*t3-3*t2+1)*p[i].y+(t3-2*t2+t)*h*slopes[i]+(-2*t3+3*t2)*p[i+1].y+(t3-t2)*h*slopes[i+1]
 }
}
struct FreeCrop:Codable,Equatable {
 var enabled=false
 // Top-left normalized coordinates in the oriented, straightened source frame.
 var x=0.0,y=0.0,width=1.0,height=1.0
 var straighten=0.0
 var active:Bool{enabled || abs(straighten)>0.00001}
 func validate()throws{guard [x,y,width,height,straighten].allSatisfy({$0.isFinite}),x>=0,y>=0,width>=0.02,height>=0.02,x+width<=1.000001,y+height<=1.000001,abs(straighten)<=45 else{throw LabError(message:"裁切范围无效")}}
}
struct CropGeometry {
 static func orientedSize(_ size:CGSize,grade:Grade)->CGSize{grade.advanced.quarterTurns % 2 == 0 ? size:CGSize(width:size.height,height:size.width)}
 static func orientAndStraighten(_ input:CIImage,grade:Grade)->CIImage {
  var image=input
  if grade.advanced.flipH{image=image.oriented(.upMirrored)}
  if grade.advanced.flipV{image=image.oriented(.downMirrored)}
  for _ in 0..<max(0,grade.advanced.quarterTurns % 4){image=image.oriented(.right)}
  image=image.transformed(by:CGAffineTransform(translationX:-image.extent.minX,y:-image.extent.minY))
  let e=image.extent,angle=grade.crop.straighten * .pi/180
  if abs(angle)>0.000001{
   let c=abs(cos(angle)),s=abs(sin(angle)),z=max(c+e.height/e.width*s,c+e.width/e.height*s)
   image=image.transformed(by:CGAffineTransform(translationX:-e.midX,y:-e.midY)).transformed(by:CGAffineTransform(rotationAngle: -angle)).transformed(by:CGAffineTransform(scaleX:z,y:z)).transformed(by:CGAffineTransform(translationX:e.midX,y:e.midY)).cropped(to:e)
  }
  return image
 }
 static func apply(_ image:CIImage,grade:Grade)->CIImage {
  guard grade.crop.active else{return image}
  var result=orientAndStraighten(image,grade:grade)
  if grade.crop.enabled{
   let e=result.extent,c=grade.crop
   let r=CGRect(x:e.width*c.x,y:e.height*(1-c.y-c.height),width:e.width*c.width,height:e.height*c.height)
   result=result.cropped(to:r).transformed(by:CGAffineTransform(translationX:-r.minX,y:-r.minY))
  }
  return result
 }
}
final class CurveTableCache {
 private var tables:[Int:([CurvePoint],CIImage)]=[:]
 private func table(_ channel:Int,_ points:[CurvePoint])->CIImage {
  if let entry=tables[channel],entry.0==points{return entry.1}
  let spline=FilmCurveSpline(points)
  var samples=[Float](repeating:1,count:4096*4)
  for i in 0..<4096 {
   let y=Float(spline.at(Double(i)/4095))
   samples[i*4]=y;samples[i*4+1]=y;samples[i*4+2]=y
  }
  let result=CIImage(bitmapData:samples.withUnsafeBytes{Data($0)},bytesPerRow:4096*16,size:CGSize(width:4096,height:1),format:.RGBAf,colorSpace:nil)
  tables[channel]=(points,result)
  return result
 }
 static let kernel=CIKernel(source:"""
 float lookup(sampler table, float v) {float t=clamp(v,0.0,1.0);return sample(table,vec2(t*4095.0+0.5,0.5)).r+v-t;}
 kernel vec4 freeCurve(sampler source, sampler table, float channel){vec4 s=sample(source,samplerCoord(source));vec3 c=s.rgb;
 if(channel<0.5){c=vec3(lookup(table,c.r),lookup(table,c.g),lookup(table,c.b));}
 else if(channel<1.5){float y=dot(c,vec3(0.2126,0.7152,0.0722));c+=vec3(lookup(table,y)-y);}
 else if(channel<2.5)c.r=lookup(table,c.r);else if(channel<3.5)c.g=lookup(table,c.g);else c.b=lookup(table,c.b);
 return vec4(c,s.a);}
 """)
 func apply(_ image:CIImage,curves:FreeCurves)->CIImage{
  guard curves.enabled,let kernel=Self.kernel else{return image}
  var result=image
  for (i,points) in curves.channels.enumerated() where points.contains(where:{abs($0.x-$0.y)>0.000001}) {
   let table=table(i,points)
   result=kernel.apply(extent:result.extent,roiCallback:{index,rect in index==1 ? table.extent:rect},arguments:[result,table,Double(i)]) ?? result
  }
  return result
 }
}
