import Foundation
import CoreImage
import AVFoundation

struct InputProfile:Codable,Identifiable {
 let id:String;let name:String;let matrix:[Double];let count:Int;let minimum:Double;let maximum:Double
}
final class ColorPipeline: @unchecked Sendable {
 static let shared=ColorPipeline()
 let profiles:[InputProfile]
 private var curves:[String:CIImage]=[:]
 let linear=CGColorSpace(name:CGColorSpace.extendedLinearSRGB)!
 let rec709=CGColorSpace(name:CGColorSpace.coreMedia709)!
 init(){let dir=Bundle.main.resourceURL!.appendingPathComponent("ColorResources");profiles=(try? JSONDecoder().decode([InputProfile].self,from:Data(contentsOf:dir.appendingPathComponent("catalog.json")))) ?? []
  for p in profiles{if let d=try? Data(contentsOf:dir.appendingPathComponent(p.id+".bin")){curves[p.id]=CIImage(bitmapData:d,bytesPerRow:p.count*16,size:CGSize(width:p.count,height:1),format:.RGBAf,colorSpace:nil)}}
 }
 static func detected(_ buffer:CVPixelBuffer)->String {
  let tf=CVBufferCopyAttachment(buffer,kCVImageBufferTransferFunctionKey,nil) as? String ?? ""
  if tf.contains("2084"){return "pq"};if tf.contains("HLG") || tf.contains("2100"){return "hlg"};return "auto"
 }
 func decode(_ buffer:CVPixelBuffer,grade:Grade)->CIImage {
  let id=grade.inputProfile=="auto" ? Self.detected(buffer):grade.inputProfile
  if id=="auto" {return CIImage(cvPixelBuffer:buffer)}
  if id=="rec709"{return CIImage(cvPixelBuffer:buffer,options:[.colorSpace:rec709])}
  if id=="srgb"{return CIImage(cvPixelBuffer:buffer,options:[.colorSpace:CGColorSpace(name:CGColorSpace.sRGB)!])}
  let raw=CIImage(cvPixelBuffer:buffer,options:[.colorSpace:NSNull()])
  return decodeRaw(raw,profile:id,legal:grade.codeRange=="legal")
 }
 func decodeRaw(_ raw:CIImage,profile id:String,legal:Bool=false)->CIImage {
  guard let p=profiles.first(where:{$0.id==id}),let curve=curves[id],let kernel=Self.decodeKernel else{return raw}
  let m=p.matrix
  return kernel.apply(extent:raw.extent,roiCallback:{i,rect in i==1 ? curve.extent:rect},arguments:[raw,curve,Double(p.count),p.minimum,p.maximum,CIVector(x:m[0],y:m[1],z:m[2]),CIVector(x:m[3],y:m[4],z:m[5]),CIVector(x:m[6],y:m[7],z:m[8]),id=="hlg" ? 1.0:0.0,legal ? 1.0:0.0]) ?? raw
 }
 static let decodeKernel=CIKernel(source:"""
 kernel vec4 decodeInput(sampler source, sampler curve, float count, float lo, float hi, vec3 r, vec3 g, vec3 b, float hlg, float legal) {
 vec4 v=sample(source,samplerCoord(source));
 vec3 c=v.rgb;
 if(legal>0.5)c=c*(876.0/1023.0)+vec3(64.0/1023.0);
 vec3 t=clamp((c-vec3(lo))/(hi-lo),0.0,1.0)*(count-1.0)+vec3(0.5);
 c=vec3(sample(curve,vec2(t.r,0.5)).r,sample(curve,vec2(t.g,0.5)).r,sample(curve,vec2(t.b,0.5)).r);
 if(hlg>0.5){float y=max(dot(c,vec3(0.2627,0.6780,0.0593)),0.000001);c*=pow(y,0.2)*(1000.0/203.0);}
 return vec4(dot(c,r),dot(c,g),dot(c,b),v.a);
 }
 """)
 // Explicit transfer functions: the returned image carries numeric output code values.
 // It is written with colorSpace:nil and matching CV/AV color tags, avoiding a second transfer.
 static let outputKernel=CIColorKernel(source:"""
 kernel vec4 encodeOutput(__sample image, float mode, float peak, float film) {
 vec3 c=max(image.rgb,vec3(0.0));float y=max(dot(c,vec3(0.2126,0.7152,0.0722)),0.000001);
 if(mode<0.5){float mapped=y>0.75 ? 0.75+0.25*(1.0-exp(-(y-0.75)/0.25)):y;c*=mapped/y;
 vec3 low=4.5*c;vec3 high=1.099*pow(c,vec3(0.45))-vec3(0.099);return vec4(mix(low,high,step(vec3(0.018),c)),image.a);}
 if(film>0.5)c*=1.0+smoothstep(0.4,1.0,y)*(peak/203.0-1.0);
 c=vec3(dot(c,vec3(0.6274039,0.3292830,0.0433131)),dot(c,vec3(0.0690973,0.9195404,0.0113623)),dot(c,vec3(0.0163914,0.0880133,0.8955953)));
 c=clamp(c,0.0,peak/203.0);
 if(mode<1.5){vec3 n=pow(c*(203.0/10000.0),vec3(0.1593017578125));return vec4(pow((vec3(0.8359375)+18.8515625*n)/(vec3(1.0)+18.6875*n),vec3(78.84375)),image.a);}
 c*=203.0/1000.0;float yd=max(dot(c,vec3(0.2627,0.6780,0.0593)),0.000001);c*=pow(yd,-1.0/6.0);
 vec3 low=sqrt(3.0*c);vec3 high=0.17883277*log(max(12.0*c-vec3(0.28466892),vec3(0.000001)))+vec3(0.55991073);
 return vec4(mix(low,high,step(vec3(1.0/12.0),c)),image.a);
 }
 """)
 func encode(_ image:CIImage,grade:Grade,output:String?=nil)->CIImage {
  let mode=output ?? grade.outputSpace
  return Self.outputKernel!.apply(extent:image.extent,arguments:[image,mode=="pq" ? 1.0:(mode=="hlg" ? 2.0:0.0),grade.hdrPeak,grade.filmEnabled ? 1.0:0.0])!
 }
 func monitor(_ image:CIImage,grade:Grade)->CIImage {
  encode(image,grade:grade,output:"sdr").matchedToWorkingSpace(from:rec709) ?? image
 }
 static func tags(_ mode:String)->(String,String,String) {
  mode=="sdr" ? (AVVideoColorPrimaries_ITU_R_709_2,AVVideoTransferFunction_ITU_R_709_2,AVVideoYCbCrMatrix_ITU_R_709_2):(AVVideoColorPrimaries_ITU_R_2020,mode=="pq" ? AVVideoTransferFunction_SMPTE_ST_2084_PQ:AVVideoTransferFunction_ITU_R_2100_HLG,AVVideoYCbCrMatrix_ITU_R_2020)
 }
}
