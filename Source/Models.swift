import Foundation
import AppKit

struct FilmStock: Identifiable, Codable {
 var profileOrigin:String? = nil
 var derivedFrom:String? = nil
 var id: String; var name: String; var positive: Bool; var monochrome: Bool; var printStock: String; var isPrint: Bool
 static func load(_ root: URL) -> [FilmStock] {
  if let data=try? Data(contentsOf:root.appendingPathComponent("StockIndex.json")),
     let index=try? JSONDecoder().decode([FilmStock].self,from:data), !index.isEmpty,
     Set(index.map(\.id)).count==index.count {return index}
  let urls = (try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("profiles"), includingPropertiesForKeys: nil)) ?? []
  return urls.compactMap { url in
   guard let d = try? Data(contentsOf:url), let j = try? JSONSerialization.jsonObject(with:d) as? [String:Any], var i=j["info"] as? [String:Any] else{return nil}
   if let base=j["derived_from"] as? String,let data=try? Data(contentsOf:root.appendingPathComponent("profiles/\(base).json")),let parent=try? JSONSerialization.jsonObject(with:data) as? [String:Any],let info=parent["info"] as? [String:Any]{i=info.merging(i){_,new in new};i["stock"]=url.deletingPathExtension().lastPathComponent}
   guard let id=i["stock"] as? String else{return nil}
   return FilmStock(id:id,name:i["name"] as? String ?? id,positive:i["type"] as? String == "positive",monochrome:["bw","monochrome"].contains(i["channel_model"] as? String ?? ""),printStock:i["target_print"] as? String ?? "kodak_portra_endura",isPrint:i["stage"] as? String == "printing")
  }.sorted { $0.name < $1.name }
 }
}
struct Grade: Codable, Equatable {
 var pointCurves = FreeCurves()
 var crop = FreeCrop()
 var advanced = AdvancedGrade()
 var filmEnabled = true
 var film = "kodak_portra_400", paper = "kodak_portra_endura"
 var filmExposure = 0.0, format = 35.0, filmGamma = 1.0
 var grain = 0.35, halation = 1.0, scatter = 1.0, couplers = 1.0
 var printExposure = 0.0, yellow = 0.0, magenta = 0.0, preflash = 0.0, glare = 0.0
 var exposure = 0.0, temperature = 6500.0, tint = 0.0
 var contrast = 1.0, saturation = 1.0, vibrance = 0.0
 var highlights = 0.0, shadows = 0.0, black = 0.0, white = 0.0
 var liftR = 0.0, liftG = 0.0, liftB = 0.0
 var midR = 0.0, midG = 0.0, midB = 0.0
 var gainR = 0.0, gainG = 0.0, gainB = 0.0
 var curve = [0.0,0.25,0.5,0.75,1.0]
 var hue = Array(repeating:0.0,count:8)
 var sat = Array(repeating:0.0,count:8)
 var lum = Array(repeating:0.0,count:8)
 var sharpness = 0.0, denoise = 0.0, vignette = 0.0
 var maskEnabled = false, maskX = 0.5, maskY = 0.5, maskRadius = 0.4, maskFeather = 0.6, maskExposure = 0.0, maskInvert = false
 var lutName = "", lutSize = 0, lutData: Data? = nil, lutMix = 1.0
 var inputProfile = "auto"
 var codeRange = "native"
 var outputSpace = "sdr"
 var hdrPeak = 1000.0
 var frameStyle = "none"
 var aspect = "source"
 var frameWidth = 0.05
 var fillFrame = false
 static let neutral = Grade(filmEnabled:false)
}
struct Clip: Identifiable, Codable {
 var rating:Int? = nil
 var versions:[LookVersion]? = nil
 var id = UUID()
 var path: String
 var duration: Double
 var width: Int; var height: Int; var fps: Double
 var grade = Grade()
 var status = "就绪"
 var url: URL { URL(fileURLWithPath:path) }
 var name: String {url.lastPathComponent}
 var info: String { "\(width) × \(height) · \(String(format:"%.2f",fps)) fps · \(timeLabel(duration))" }
}
struct LookVersion: Identifiable, Codable {
 var id = UUID()
 var title:String
 var grade:Grade
}
struct Project: Codable { var version = 1; var clips:[Clip]; var active:UUID?; var interchange:ExchangeTemplate? = nil; var id:UUID? = nil; var name:String? = nil; var resumePath:String? = nil }
func timeLabel(_ seconds:Double) -> String {
 let t = seconds.isFinite ? max(0,seconds) : 0
 return String(format:"%02d:%02d.%01d",Int(t)/60,Int(t)%60,Int(t*10)%10)
}
struct LabError: LocalizedError { let message:String; var errorDescription:String? {message} }

extension Grade {
 enum CodingKeys:String,CodingKey { case pointCurves, crop, advanced, filmEnabled, film, paper, filmExposure, format, filmGamma, grain, halation, scatter, couplers, printExposure, yellow, magenta, preflash, glare, exposure, temperature, tint, contrast, saturation, vibrance, highlights, shadows, black, white, liftR, liftG, liftB, midR, midG, midB, gainR, gainG, gainB, curve, hue, sat, lum, sharpness, denoise, vignette, maskEnabled, maskX, maskY, maskRadius, maskFeather, maskExposure, maskInvert, lutName, lutSize, lutData, lutMix, inputProfile, codeRange, outputSpace, hdrPeak, frameStyle, aspect, frameWidth, fillFrame }
 init(from decoder:Decoder) throws {
 self.init()
 let c=try decoder.container(keyedBy:CodingKeys.self)
 pointCurves = try c.decodeIfPresent(FreeCurves.self,forKey:.pointCurves) ?? pointCurves
 crop = try c.decodeIfPresent(FreeCrop.self,forKey:.crop) ?? crop
 try pointCurves.validate();try crop.validate()
 if let a=try c.decodeIfPresent(AdvancedGrade.self,forKey:.advanced){advanced=a}else{advanced.filterScale=1}
 filmEnabled = try c.decodeIfPresent(type(of:filmEnabled),forKey:.filmEnabled) ?? filmEnabled
 film = try c.decodeIfPresent(type(of:film),forKey:.film) ?? film
 paper = try c.decodeIfPresent(type(of:paper),forKey:.paper) ?? paper
 filmExposure = try c.decodeIfPresent(type(of:filmExposure),forKey:.filmExposure) ?? filmExposure
 format = try c.decodeIfPresent(type(of:format),forKey:.format) ?? format
 filmGamma = try c.decodeIfPresent(type(of:filmGamma),forKey:.filmGamma) ?? filmGamma
 grain = try c.decodeIfPresent(type(of:grain),forKey:.grain) ?? grain
 halation = try c.decodeIfPresent(type(of:halation),forKey:.halation) ?? halation
 scatter = try c.decodeIfPresent(type(of:scatter),forKey:.scatter) ?? scatter
 couplers = try c.decodeIfPresent(type(of:couplers),forKey:.couplers) ?? couplers
 printExposure = try c.decodeIfPresent(type(of:printExposure),forKey:.printExposure) ?? printExposure
 yellow = try c.decodeIfPresent(type(of:yellow),forKey:.yellow) ?? yellow
 magenta = try c.decodeIfPresent(type(of:magenta),forKey:.magenta) ?? magenta
 preflash = try c.decodeIfPresent(type(of:preflash),forKey:.preflash) ?? preflash
 glare = try c.decodeIfPresent(type(of:glare),forKey:.glare) ?? glare
 exposure = try c.decodeIfPresent(type(of:exposure),forKey:.exposure) ?? exposure
 temperature = try c.decodeIfPresent(type(of:temperature),forKey:.temperature) ?? temperature
 tint = try c.decodeIfPresent(type(of:tint),forKey:.tint) ?? tint
 contrast = try c.decodeIfPresent(type(of:contrast),forKey:.contrast) ?? contrast
 saturation = try c.decodeIfPresent(type(of:saturation),forKey:.saturation) ?? saturation
 vibrance = try c.decodeIfPresent(type(of:vibrance),forKey:.vibrance) ?? vibrance
 highlights = try c.decodeIfPresent(type(of:highlights),forKey:.highlights) ?? highlights
 shadows = try c.decodeIfPresent(type(of:shadows),forKey:.shadows) ?? shadows
 black = try c.decodeIfPresent(type(of:black),forKey:.black) ?? black
 white = try c.decodeIfPresent(type(of:white),forKey:.white) ?? white
 liftR = try c.decodeIfPresent(type(of:liftR),forKey:.liftR) ?? liftR
 liftG = try c.decodeIfPresent(type(of:liftG),forKey:.liftG) ?? liftG
 liftB = try c.decodeIfPresent(type(of:liftB),forKey:.liftB) ?? liftB
 midR = try c.decodeIfPresent(type(of:midR),forKey:.midR) ?? midR
 midG = try c.decodeIfPresent(type(of:midG),forKey:.midG) ?? midG
 midB = try c.decodeIfPresent(type(of:midB),forKey:.midB) ?? midB
 gainR = try c.decodeIfPresent(type(of:gainR),forKey:.gainR) ?? gainR
 gainG = try c.decodeIfPresent(type(of:gainG),forKey:.gainG) ?? gainG
 gainB = try c.decodeIfPresent(type(of:gainB),forKey:.gainB) ?? gainB
 curve = try c.decodeIfPresent(type(of:curve),forKey:.curve) ?? curve
 hue = try c.decodeIfPresent(type(of:hue),forKey:.hue) ?? hue
 sat = try c.decodeIfPresent(type(of:sat),forKey:.sat) ?? sat
 lum = try c.decodeIfPresent(type(of:lum),forKey:.lum) ?? lum
 sharpness = try c.decodeIfPresent(type(of:sharpness),forKey:.sharpness) ?? sharpness
 denoise = try c.decodeIfPresent(type(of:denoise),forKey:.denoise) ?? denoise
 vignette = try c.decodeIfPresent(type(of:vignette),forKey:.vignette) ?? vignette
 maskEnabled = try c.decodeIfPresent(type(of:maskEnabled),forKey:.maskEnabled) ?? maskEnabled
 maskX = try c.decodeIfPresent(type(of:maskX),forKey:.maskX) ?? maskX
 maskY = try c.decodeIfPresent(type(of:maskY),forKey:.maskY) ?? maskY
 maskRadius = try c.decodeIfPresent(type(of:maskRadius),forKey:.maskRadius) ?? maskRadius
 maskFeather = try c.decodeIfPresent(type(of:maskFeather),forKey:.maskFeather) ?? maskFeather
 maskExposure = try c.decodeIfPresent(type(of:maskExposure),forKey:.maskExposure) ?? maskExposure
 maskInvert = try c.decodeIfPresent(type(of:maskInvert),forKey:.maskInvert) ?? maskInvert
 lutName = try c.decodeIfPresent(type(of:lutName),forKey:.lutName) ?? lutName
 lutSize = try c.decodeIfPresent(type(of:lutSize),forKey:.lutSize) ?? lutSize
 lutData = try c.decodeIfPresent(type(of:lutData),forKey:.lutData) ?? lutData
 lutMix = try c.decodeIfPresent(type(of:lutMix),forKey:.lutMix) ?? lutMix
 inputProfile = try c.decodeIfPresent(type(of:inputProfile),forKey:.inputProfile) ?? inputProfile
 codeRange = try c.decodeIfPresent(type(of:codeRange),forKey:.codeRange) ?? codeRange
 outputSpace = try c.decodeIfPresent(type(of:outputSpace),forKey:.outputSpace) ?? outputSpace
 hdrPeak = try c.decodeIfPresent(type(of:hdrPeak),forKey:.hdrPeak) ?? hdrPeak
 frameStyle = try c.decodeIfPresent(type(of:frameStyle),forKey:.frameStyle) ?? frameStyle
 aspect = try c.decodeIfPresent(type(of:aspect),forKey:.aspect) ?? aspect
 frameWidth = try c.decodeIfPresent(type(of:frameWidth),forKey:.frameWidth) ?? frameWidth
 fillFrame = try c.decodeIfPresent(type(of:fillFrame),forKey:.fillFrame) ?? fillFrame
 guard [advanced.redCurve,advanced.greenCurve,advanced.blueCurve,advanced.lumaCurve].allSatisfy({$0.count==5 && $0.allSatisfy({$0.isFinite})}), curve.count==5,hue.count==8,sat.count==8,lum.count==8 else {throw LabError(message:"调色配方数组长度不正确")}
 }

}
