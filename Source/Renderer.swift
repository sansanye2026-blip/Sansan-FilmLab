import Foundation
import CoreImage
import Metal
import AVFoundation

// The C API transfers one texture reference with each result. Keep that
// reference alive for as long as Core Image may lazily read the bitmap.
private final class FilmOutputLifetime: @unchecked Sendable {
 private var result:spk_result
 init(_ result:spk_result){self.result=result}
 deinit{spk_result_free(&result)}
}

// Created per preview item, read/written only while FilmRenderer.lock is held.
// Post-print edits and moving the comparison divider reuse this one negative.
// Exports and arbitrary CIImages never consult this cache.
final class PreviewFilmCache: @unchecked Sendable {
 struct Key:Equatable {
  let time:Double,seed:UInt64,wire:String,extent:CGRect,source:CGRect
  let input:String,range:String,temperature:Double,tint:Double,crop:FreeCrop
  let flipH:Bool,flipV:Bool,turns:Int,gateX:Double,gateY:Double,nativeHue:Bool
 }
 var last:(key:Key,image:CIImage)?
}

final class FilmRenderer: @unchecked Sendable {
 static let shared = FilmRenderer()
 let device = MTLCreateSystemDefaultDevice()!
 let context: CIContext
 let lock = NSLock()
 let curveCache=CurveTableCache()
 private static let identityCurve=[0.0,0.25,0.5,0.75,1.0]
 private var upload:MTLBuffer?
 private var lastWire:(grade:Grade,size:CGSize,seed:UInt64,json:String)?
 private var pressureSource:DispatchSourceMemoryPressure?
 private func wire(_ grade:Grade,size:CGSize,seed:UInt64)throws->String {
  if let previous=lastWire,previous.seed==seed,previous.size==size,previous.grade==grade{return previous.json}
  let params=parameters(grade,size:size,seed:seed)
  let json=String(decoding:try JSONSerialization.data(withJSONObject:params,options:[.sortedKeys]),as:UTF8.self)
  lastWire=(grade,size,seed,json)
  return json
 }
 func reclaimScratch(){
  lock.lock();defer{lock.unlock()}
  upload=nil;lastWire=nil
  if let engine{_ = spk_trim_pool(engine,0)}
  context.clearCaches()
 }
 var engine: OpaquePointer?
 let resources: URL
 var stocks:[FilmStock] = []
 var failure:String?
 let linear = CGColorSpace(name:CGColorSpace.extendedLinearSRGB)!
 let prophoto = CGColorSpace(name:CGColorSpace.rommrgb)!
 let srgb = CGColorSpace(name:CGColorSpace.sRGB)!
 init() {
  resources = Bundle.main.resourceURL!.appendingPathComponent("engine")
  context = CIContext(mtlDevice:device,options:[.workingColorSpace:CGColorSpace(name:CGColorSpace.extendedLinearSRGB)!, .cacheIntermediates:false])
  stocks = FilmStock.load(resources)
  let source=DispatchSource.makeMemoryPressureSource(eventMask:[.warning,.critical],queue:.global(qos:.utility))
  source.setEventHandler{[weak self] in self?.reclaimScratch()}
  pressureSource=source;source.resume()
 }
 func compatiblePaper(_ grade:Grade)->String {
  guard let film=stocks.first(where:{$0.id==grade.film}) else{return grade.paper}
  let paper=stocks.first{$0.id==grade.paper}
  return paper?.monochrome == film.monochrome ? grade.paper:film.printStock
 }
 func initialize() throws {
  if engine != nil {return}
  setenv("SPK_V2_REFERENCE_OPTICAL","1",1)
  setenv("SPK_CHECKPOINT_MODE","off",1)
  engine = spk_engine_create(resources.path,Unmanaged.passUnretained(device as AnyObject).toOpaque())
  if engine == nil { throw LabError(message:String(cString:spk_last_error(nil))) }
 }
 func render(_ source:CIImage, grade:Grade, time:Double, seed:UInt64, maxEdge:Double = 0, bypass:Bool = false,previewCache:PreviewFilmCache?=nil) throws -> CIImage {
  lock.lock(); defer {lock.unlock()}
  let prepared=CropGeometry.apply(source,grade:grade)
  if bypass {return prepared}
  let bounds=prepared.extent
  let scale = maxEdge > 0 ? min(1,maxEdge/max(bounds.width,bounds.height)) : 1
  var image=prepared.transformed(by:CGAffineTransform(translationX:-bounds.minX,y:-bounds.minY)).transformed(by:CGAffineTransform(scaleX:scale,y:scale))
  image=FilmGate.prepare(image,grade:grade)
  let extent=CGRect(x:0,y:0,width:max(2,floor(image.extent.width)),height:max(2,floor(image.extent.height)))
  image=image.cropped(to:extent)
  // Explicit artistic input exposure/WB, applied before film. Core Image decodes the video transfer tags.
  image=image.applyingFilter("CITemperatureAndTint",parameters:["inputNeutral":CIVector(x:grade.temperature,y:grade.tint),"inputTargetNeutral":CIVector(x:6500,y:0)])
  if grade.filmEnabled {
   try initialize()
   let json=try wire(grade,size:extent.size,seed:seed)
   let a=grade.advanced
   let key=PreviewFilmCache.Key(time:time,seed:seed,wire:json,extent:extent,source:source.extent,
    input:grade.inputProfile,range:grade.codeRange,temperature:grade.temperature,tint:grade.tint,crop:grade.crop,
    flipH:a.flipH,flipV:a.flipV,turns:a.quarterTurns,gateX:a.cropX,gateY:a.cropY,nativeHue:a.optics.nativeHue)
   if let previous=previewCache?.last,previous.key==key {
    image=previous.image
   }else{
    let w=Int(extent.width),h=Int(extent.height)
    guard w>0,h>0,w<=device.maxBufferLength/16/h else{throw LabError(message:"当前画面超出 Metal 缓冲容量")}
    let bytes=w*h*16
    if upload == nil || upload!.length<bytes || (upload!.length>32*1024*1024 && bytes<upload!.length/4) {
     upload=nil
     upload=device.makeBuffer(length:bytes,options:.storageModeShared)
    }
    guard let buffer=upload else{throw LabError(message:"无法分配视频帧的 Metal 缓冲，请释放内存后重试")}
    context.render(image,toBitmap:buffer.contents(),rowBytes:w*16,bounds:extent,format:.RGBAf,colorSpace:linear)
    sl_set_frame_seed(seed ^ UInt64(max(0,(time*60000).rounded())))
    sl_set_native_hue(a.optics.nativeHue ? 1 : 0)
    defer{sl_set_native_hue(0)}
    var input=spk_device_image(buffer:Unmanaged.passUnretained(buffer as AnyObject).toOpaque(),width:UInt32(w),height:UInt32(h),channels:4)
    let session=withExtendedLifetime(buffer){spk_open_device(engine,&input,json,nil)}
    guard let session else { throw LabError(message:String(cString:spk_last_error(engine))) }
    defer {spk_session_release(session)}
    var result=spk_result()
    guard spk_render(session,"full",&result)==0 else {throw LabError(message:String(cString:spk_last_error(engine)))}
    let lifetime=FilmOutputLifetime(result)
    guard let address=result.rgba16,result.width>0,result.height>0,result.row_stride_px>=result.width else{throw LabError(message:"显影未返回完整画面")}
    let rowBytes=Int(result.row_stride_px)*8
    let data=Data(bytesNoCopy:UnsafeMutableRawPointer(mutating:address),count:rowBytes*Int(result.height),
                  deallocator:.custom{ [lifetime] _,_ in withExtendedLifetime(lifetime){} })
    image=CIImage(bitmapData:data,bytesPerRow:rowBytes,size:CGSize(width:Int(result.width),height:Int(result.height)),format:.RGBA16,colorSpace:prophoto)
    previewCache?.last=(key,image)
   }
  }
  image=image.applyingFilter("CITemperatureAndTint",parameters:["inputNeutral":CIVector(x:grade.advanced.postTemperature,y:grade.advanced.postTint),"inputTargetNeutral":CIVector(x:6500,y:0)])
  image=image.applyingFilter("CIColorMatrix",parameters:["inputBiasVector":CIVector(x:grade.advanced.masterR,y:grade.advanced.masterG,z:grade.advanced.masterB,w:0)])
  image=image.applyingFilter("CIExposureAdjust",parameters:[kCIInputEVKey:grade.exposure])
  image=image.applyingFilter("CIColorControls",parameters:[kCIInputContrastKey:grade.contrast,kCIInputSaturationKey:grade.saturation,kCIInputBrightnessKey:grade.advanced.brightness])
  image=image.applyingFilter("CIVibrance",parameters:[kCIInputAmountKey:grade.vibrance])
  if grade.highlights != 0 || grade.shadows != 0 {
   image=image.applyingFilter("CIHighlightShadowAdjust",parameters:["inputHighlightAmount":1-grade.highlights,"inputShadowAmount":grade.shadows])
  }
  let levels:[String:Any]=["inputRVector":CIVector(x:1+grade.white-grade.black,y:0,z:0,w:0),"inputGVector":CIVector(x:0,y:1+grade.white-grade.black,z:0,w:0),"inputBVector":CIVector(x:0,y:0,z:1+grade.white-grade.black,w:0),"inputBiasVector":CIVector(x:grade.black,y:grade.black,z:grade.black,w:0)]
  image=image.applyingFilter("CIColorMatrix",parameters:levels)
  if let kernel=Self.wheels {
   image=kernel.apply(extent:image.extent,arguments:[image,CIVector(x:grade.liftR,y:grade.liftG,z:grade.liftB),CIVector(x:grade.midR,y:grade.midG,z:grade.midB),CIVector(x:grade.gainR,y:grade.gainG,z:grade.gainB)]) ?? image
  }
  if grade.curve != Self.identityCurve {
   var p:[String:Any]=[:]
   for i in 0..<5 {p["inputPoint\(i)"]=CIVector(x:Double(i)/4,y:grade.curve[i])}
   image=image.applyingFilter("CIToneCurve",parameters:p)
  }
  if let kernel=Self.channelCurve {
   for (channel,values) in [grade.advanced.lumaCurve,grade.advanced.redCurve,grade.advanced.greenCurve,grade.advanced.blueCurve].enumerated() where values != Self.identityCurve {
    image=kernel.apply(extent:image.extent,arguments:[image,CIVector(x:values[0],y:values[1],z:values[2],w:values[3]),values[4],Double(channel)]) ?? image
   }
  }
  image=curveCache.apply(image,curves:grade.pointCurves)
  if let kernel=Self.hsl {
   for i in 0..<8 where grade.hue[i] != 0 || grade.sat[i] != 0 || grade.lum[i] != 0 {
    image=kernel.apply(extent:image.extent,arguments:[image,Double(i)/8,grade.hue[i],grade.sat[i],grade.lum[i]]) ?? image
   }
  }
  if let data=grade.lutData, grade.lutSize>1 {
   let lut=image.applyingFilter("CIColorCubeWithColorSpace",parameters:["inputCubeDimension":grade.lutSize,"inputCubeData":data,"inputColorSpace":srgb])
   image=lut.applyingFilter("CIDissolveTransition",parameters:["inputTargetImage":image,"inputTime":1-grade.lutMix])
  }
  if grade.maskEnabled {
   let e=image.extent, radius=CGFloat(grade.maskRadius)*min(e.width,e.height)
   var mask=CIImage(color:.black).cropped(to:e)
   let filter=CIFilter(name:"CIRadialGradient",parameters:["inputCenter":CIVector(x:e.width*grade.maskX,y:e.height*(1-grade.maskY)),"inputRadius0":radius*(1-grade.maskFeather),"inputRadius1":radius,"inputColor0":CIColor.white,"inputColor1":CIColor.black])!
   mask=filter.outputImage!.cropped(to:e)
   if grade.maskInvert {mask=mask.applyingFilter("CIColorInvert")}
   let adjusted=image.applyingFilter("CIExposureAdjust",parameters:[kCIInputEVKey:grade.maskExposure])
   image=adjusted.applyingFilter("CIBlendWithMask",parameters:[kCIInputBackgroundImageKey:image,kCIInputMaskImageKey:mask])
  }
  if grade.denoise>0 {image=image.applyingFilter("CINoiseReduction",parameters:["inputNoiseLevel":grade.denoise*0.1,"inputSharpness":0.4])}
  if grade.sharpness>0 {image=image.applyingFilter("CISharpenLuminance",parameters:[kCIInputSharpnessKey:grade.sharpness])}
  if grade.vignette>0 {image=image.applyingFilter("CIVignette",parameters:[kCIInputIntensityKey:grade.vignette,kCIInputRadiusKey:min(extent.width,extent.height)*0.5])}
  if grade.frameStyle=="negative",grade.filmEnabled{return image.transformed(by:CGAffineTransform(scaleX:1/scale,y:1/scale))}
  return image.cropped(to:extent).transformed(by:CGAffineTransform(scaleX:bounds.width/extent.width,y:bounds.height/extent.height)).transformed(by:CGAffineTransform(translationX:bounds.minX,y:bounds.minY)).cropped(to:bounds)
 }
 static let wheels=CIColorKernel(source:"""
 kernel vec4 wheels(__sample s, vec3 lo, vec3 mid, vec3 hi) {
 float y=clamp(dot(s.rgb,vec3(0.2126,0.7152,0.0722)),0.0,1.0);
 vec3 c=s.rgb+lo*pow(1.0-y,2.0)+mid*(4.0*y*(1.0-y))+hi*y*y;
 return vec4(c,s.a);
 }
 """)
 static let hsl=CIColorKernel(source:"""
 kernel vec4 sector(__sample s, float center, float hue, float sat, float lum) {
 vec3 c=s.rgb; float mx=max(c.r,max(c.g,c.b));float mn=min(c.r,min(c.g,c.b));float d=mx-mn;
 float h=0.0;if(d>0.00001){if(mx==c.r){h=(c.g-c.b)/d;}else if(mx==c.g){h=2.0+(c.b-c.r)/d;}else{h=4.0+(c.r-c.g)/d;}h=fract(h/6.0+1.0);}
 float dist=abs(h-center);dist=min(dist,1.0-dist);float w=1.0-smoothstep(0.04,0.18,dist); w*=smoothstep(0.0,0.1,d);
 float hh=fract(h+hue*w+1.0);float ss=mx>0.00001?d/mx:0.0;ss=clamp(ss*(1.0+sat*w),0.0,1.0);float vv=mx*exp2(lum*w);
 vec3 p=abs(fract(vec3(hh)+vec3(0.0,0.6666667,0.3333333))*6.0-3.0);
 return vec4(vv*mix(vec3(1.0),clamp(p-1.0,0.0,1.0),ss),s.a);
 }
 """)
 func composition(asset:AVAsset,grade:Grade,seed:UInt64,preview:Double=0,bypass:Bool=false,live:LiveGrade?=nil,previewOutput:String="sdr")->AVVideoComposition {
  let output=AVMutableVideoComposition(propertiesOf:asset)
  guard let track=asset.tracks(withMediaType:.video).first else{return output}
  let state=live ?? LiveGrade(grade);state.set(grade,bypass:bypass)
  output.customVideoCompositorClass=FilmCompositor.self
  output.instructions=[FilmInstruction(asset:asset,track:track,state:state,seed:seed,preview:preview,output:preview>0 ? previewOutput:grade.outputSpace)]
  let natural=CGRect(origin:.zero,size:track.naturalSize).applying(track.preferredTransform).size
  output.renderSize=FrameLayout.size(source:CGSize(width:abs(natural.width),height:abs(natural.height)),grade:grade,maxEdge:preview)
  output.sourceTrackIDForFrameTiming=track.trackID
  if preview>0,track.nominalFrameRate>30 {output.sourceTrackIDForFrameTiming=kCMPersistentTrackID_Invalid;output.frameDuration=CMTime(value:1,timescale:30)}
  let tags=ColorPipeline.tags(preview>0 ? previewOutput:grade.outputSpace)
  output.colorPrimaries=tags.0;output.colorTransferFunction=tags.1;output.colorYCbCrMatrix=tags.2
  return output
 }

}
func clipSeed(_ id:UUID)->UInt64 {id.uuidString.utf8.reduce(UInt64(1469598103934665603)){($0 ^ UInt64($1)) &* 1099511628211}}
