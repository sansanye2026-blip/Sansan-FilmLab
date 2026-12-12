import Foundation
import CoreImage

// Additive settings: older projects retain the exact pre-0.3 grading values.
struct AdvancedGrade:Codable,Equatable {
 var opticsOverrides: DarkroomOptics? = nil
 var grainOn=true, halationOn=true, antiHalation=true, glareOn=true
 var formatPreset="custom", formatBase="long"
 var printMode="paper", printEffects=true, extendedRange=false
 var filterScale=40.0
 var postTemperature=6500.0, postTint=0.0, brightness=0.0
 var masterR=0.0, masterG=0.0, masterB=0.0
 var redCurve=[0.0,0.25,0.5,0.75,1.0], greenCurve=[0.0,0.25,0.5,0.75,1.0], blueCurve=[0.0,0.25,0.5,0.75,1.0], lumaCurve=[0.0,0.25,0.5,0.75,1.0]
 var edgeFormat="135", edgeMode="strip", edgeGate="auto", edgeHoles="white", edgeText="", edgeFog=0.0, edgeLeaks=0.0, edgeSeed=42, frameNumber=1
 var dateOn=false, dateText="26 11 09", dateStyle="lcd", datePlacement="frame", dateCorner="br", dateSize=1.0, dateEV=2.0
 var flipH=false, flipV=false, quarterTurns=0, cropX=0.0, cropY=0.0
 var sceneOn=false, sceneNorm="power", highlightKnee=2.0, highlightRoom=2.0, shadowKnee = -3.0, shadowRoom=3.0, rolloff=2.0, maxLift=4.0
}
struct FilmGate {
 static let sizes:[(String,String,Double,Double)]=[("135","135 · 24 × 36",24.3,36.25),("135_half","135 半格",24,18),("135_xpan","XPan",24,65),("120_645","120 · 6 × 4.5",56,41.5),("120_6x6","120 · 6 × 6",56,56),("120_6x7","120 · 6 × 7",56,69.5),("120_6x8","120 · 6 × 8",56,76),("120_6x9","120 · 6 × 9",56,84),("120_6x12","120 · 6 × 12",56,112),("120_6x17","120 · 6 × 17",56,168),
  ("135_sprocket","135 · 宽幅齿孔",36,72),
  ("8_super","Super 8",5.79,4.01),
  ("16_super","Super 16",12.35,7.50),
  ("35_4perf","35 mm · 4 孔",24.89,18.67),
  ("65_5perf","65 mm · 5 孔",52.63,23.01),
  ("65_15perf","65 mm · 15 孔",52.63,70.41)]
 static let formats:[(String,String,Double)]=[("8mm","8 mm",4.88),("super8","Super 8",5.79),("16","16 mm",10.26),("super16","Super 16",12.52),("super35","Super 35",24.89),("65","65 mm",52.63),("110","110",17),("aps","APS",30.2),("135","135",36),("120","120 · 6 × 6",56),("4x5","4 × 5 英寸",120),("5x7","5 × 7 英寸",170),("8x10","8 × 10 英寸",245),("custom","自定义",35)]
 // New fixed apertures use the largest cut of the current picture inside the gate.
 // Old preset values keep the previous scaling, including the legacy 200 mm cap.
 static let fixedApertures:[String:(short:Double,long:Double)] = [
  "8mm":(3.68,4.88), "4x5":(96,120), "5x7":(120,170), "8x10":(194,245)
 ]
 static func filmLength(_ g:Grade, size:CGSize)->Double {
  let ratio=max(size.width,size.height)/max(1,min(size.width,size.height))
  let a=g.advanced
  if let gate=fixedApertures[a.formatPreset]{return min(gate.long,gate.short*ratio)}
  return min(200,max(4,a.formatBase=="short" ? g.format*ratio:g.format))
 }
 static func prepare(_ image:CIImage,grade:Grade)->CIImage {
  guard grade.frameStyle=="negative",grade.filmEnabled else{return image}
  let gate=sizes.first{$0.0==grade.advanced.edgeFormat} ?? sizes[0]
  let ratio=image.extent.width>=image.extent.height ? max(gate.2,gate.3)/min(gate.2,gate.3):min(gate.2,gate.3)/max(gate.2,gate.3)
  let e=image.extent
  var w=e.width,h=e.height
  if w/h>ratio{w=h*ratio}else{h=w/ratio}
  let x=(e.width-w)*(grade.advanced.cropX+1)/2,y=(e.height-h)*(grade.advanced.cropY+1)/2
  return image.cropped(to:CGRect(x:e.minX+x,y:e.minY+y,width:floor(w),height:floor(h))).transformed(by:CGAffineTransform(translationX: -e.minX-x,y: -e.minY-y))
 }
}
extension FilmRenderer {
 func parameters(_ g:Grade,size:CGSize,seed:UInt64)->[String:Any] {
  let a=g.advanced
  let stock=stocks.first{$0.id==g.film}
  let physical=g.frameStyle=="negative"
  let format=FilmGate.filmLength(g,size:size)
  var params:[String:Any] = ["product_defaults":true,"film_stock":g.film,"print_stock":compatiblePaper(g),"input_color_space":"sRGB","input_cctf_decoding":false,"output_color_space":"ProPhoto RGB","output_cctf_encoding":true,"auto_exposure":false,"exposure_compensation_ev":g.filmExposure,"film_format_mm":format,"density_curve_gamma":g.filmGamma,"grain_active":a.grainOn && g.grain>0,"grain_amount":g.grain,"halation_active":a.halationOn && (g.halation>0 || g.scatter>0),"halation_amount":g.halation,"halation_scatter_amount":g.scatter,"antihalation_removed": !a.antiHalation,"dir_couplers_active":g.couplers>0,"dir_couplers_amount":g.couplers,"print_exposure":pow(2,-g.printExposure),"filter_shift_scale":a.filterScale,"y_filter_shift":g.yellow,"m_filter_shift":g.magenta,"preflash_exposure":a.printEffects ? g.preflash:0,"glare_active":a.printEffects && a.glareOn && g.glare>0,"glare_amount":g.glare,"scan_film":stock?.positive==true || a.printMode=="scan","digital_intermediate":a.printMode=="digital","extended_dynamic_range":a.extendedRange,"overscan_active":physical,"overscan_format":a.edgeFormat,"overscan_mode":a.edgeMode,"overscan_gate":a.edgeGate,"overscan_holes":a.edgeHoles,"overscan_camera_seed":a.edgeSeed,"overscan_frame_seed":Int(seed % 2147483647),"overscan_frame_number":a.frameNumber,"overscan_fog":a.edgeFog,"overscan_leaks":a.edgeLeaks,"overscan_edge_text":a.edgeText.isEmpty ? (stock?.name.uppercased() ?? "FILM"):a.edgeText,"date_imprint_active":a.dateOn,"date_imprint_text":a.dateText,"date_imprint_style":a.dateStyle,"date_imprint_placement":a.datePlacement,"date_imprint_corner":a.dateCorner,"date_imprint_size":a.dateSize,"date_imprint_ev":a.dateEV,"scene_latitude_active":a.sceneOn && a.printMode != "digital","scene_latitude_norm":a.sceneNorm,"scene_latitude_highlight_knee":a.highlightKnee,"scene_latitude_highlight_room":a.highlightRoom,"scene_latitude_shadow_knee":a.shadowKnee,"scene_latitude_shadow_room":a.shadowRoom,"scene_latitude_rolloff":a.rolloff,"scene_latitude_max_lift":a.maxLift]
  a.opticsOverrides?.apply(to:&params,grade:g,stock:stock)
  return params
 }
 static let channelCurve=CIColorKernel(source:"""
 float cv(float x, vec4 p, float last) {float k=clamp(x,0.0,1.0)*4.0; if(k<1.0)return mix(p.x,p.y,k);if(k<2.0)return mix(p.y,p.z,k-1.0);if(k<3.0)return mix(p.z,p.w,k-2.0);return mix(p.w,last,k-3.0);}
 kernel vec4 channelCurve(__sample s, vec4 p, float last, float channel) {vec3 c=s.rgb; if(channel<0.5){float y=dot(c,vec3(0.2126,0.7152,0.0722));float n=cv(y,p,last);c+=vec3(n-y);}else if(channel<1.5)c.r=cv(c.r,p,last);else if(channel<2.5)c.g=cv(c.g,p,last);else c.b=cv(c.b,p,last);return vec4(c,s.a);}
 """)
}
