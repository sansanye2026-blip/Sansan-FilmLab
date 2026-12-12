import Foundation
import CoreImage

extension FilmRenderer {
 func latitude(_ source:CIImage,grade:Grade,seed:UInt64,meter:Bool=false)throws->[String:Any]{
  lock.lock();defer{lock.unlock()};try initialize()
  let scale=min(1,480/max(source.extent.width,source.extent.height))
  let image=source.transformed(by:CGAffineTransform(scaleX:scale,y:scale)).applyingFilter("CITemperatureAndTint",parameters:["inputNeutral":CIVector(x:grade.temperature,y:grade.tint),"inputTargetNeutral":CIVector(x:6500,y:0)])
  let w=Int(image.extent.width),h=Int(image.extent.height)
  var pixels=[Float](repeating:0,count:w*h*4)
  pixels.withUnsafeMutableBytes{context.render(image,toBitmap:$0.baseAddress!,rowBytes:w*16,bounds:CGRect(x:0,y:0,width:w,height:h),format:.RGBAf,colorSpace:linear)}
  var params=parameters(grade,size:image.extent.size,seed:seed);params["overscan_active"]=false;params["date_imprint_active"]=false;params["scene_latitude_active"]=false
  let json=String(data:try JSONSerialization.data(withJSONObject:params),encoding:.utf8)!
  sl_set_native_hue(grade.advanced.optics.nativeHue ? 1 : 0)
  defer { sl_set_native_hue(0) }
  let session=pixels.withUnsafeBufferPointer{p->OpaquePointer? in var input=spk_image(data:p.baseAddress,width:UInt32(w),height:UInt32(h),channels:4);return spk_open(engine,&input,json,nil)}
  guard let session else{throw LabError(message:String(cString:spk_last_error(engine)))}
  defer{spk_session_release(session)}
  var output:UnsafeMutablePointer<CChar>?
  let status=meter ? spk_solve(session,"exposure",&output):spk_scene_latitude(session,"{}",&output)
  guard status==0,let output else{throw LabError(message:String(cString:spk_last_error(engine)))}
  defer{spk_string_free(output)}
  return try JSONSerialization.jsonObject(with:Data(String(cString:output).utf8)) as? [String:Any] ?? [:]
 }
}
extension LabStore {
 func analyzeScene(meter:String?=nil){
  guard !analyzing,!isExporting,let clip=activeClip else{return}
  analyzing=true;let original=grade,time=currentTime
  Task{do{
   let result=try await Task.detached(priority:.userInitiated){let raw=try FrameReader.read(clip.url,seconds:time);return try FilmRenderer.shared.latitude(FrameReader.image(raw,grade:original),grade:original,seed:clipSeed(clip.id),meter:meter != nil)}.value
   guard active==clip.id,grade==original else{analyzing=false;message="分析期间参数已改变，请重新分析";return}
   if let meter,let methods=result["exposure_ev_by_method"] as? [String:Double],let ev=methods[meter] {
    var g=grade;g.filmExposure=min(8,max(-8,ev));lastHistory = .distantPast;change(g);lastHistory = .distantPast;message=String(format:"已按当前帧测光 %.2f EV · 整条视频固定",ev);analyzing=false;return
   }
   let medium=result["medium"] as? [String:Any] ?? [:]
   latitudeReport=String(format:"材料宽容度 %.2f 档 · 阴影 %.2f EV / 高光 %.2f EV",(medium["latitude_stops"] as? Double) ?? 0,(medium["shadow_ev"] as? Double) ?? 0,(medium["highlight_ev"] as? Double) ?? 0)
   guard let fit=result["fit"] as? [String:Any],fit["valid"] as? Bool==true,let d=fit["params_delta"] as? [String:Any] else{analyzing=false;message="已测量宽容度；引擎未给出可应用的置位方案";return}
   var g=grade
   g.advanced.sceneOn=d["scene_latitude_active"] as? Bool ?? false
   g.advanced.sceneNorm=d["scene_latitude_norm"] as? String ?? "power"
   g.advanced.highlightKnee=d["scene_latitude_highlight_knee"] as? Double ?? 2
   g.advanced.highlightRoom=d["scene_latitude_highlight_room"] as? Double ?? 0
   g.advanced.shadowKnee=d["scene_latitude_shadow_knee"] as? Double ?? -3
   g.advanced.shadowRoom=d["scene_latitude_shadow_room"] as? Double ?? 0
   g.advanced.rolloff=d["scene_latitude_rolloff"] as? Double ?? 2
   g.advanced.maxLift=d["scene_latitude_max_lift"] as? Double ?? 4
   lastHistory = .distantPast;change(g);lastHistory = .distantPast;message="已按当前帧固定场景置位，可撤销"
  }catch{errorMessage=error.localizedDescription};analyzing=false}
 }
}
