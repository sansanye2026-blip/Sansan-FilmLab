import CoreImage
import Foundation

// Entirely synthetic, including the highlight and high-frequency test chart.
// No imports, edits to projects or filesystem writes.
enum OpticsVerification {
    private static let w = 448, h = 252
    private static let size = CGSize(width:w, height:h)

    private static func check(_ result:Bool, _ message:String) throws {
        if !result { throw LabError(message:"Optics: " + message) }
    }

    private static func chart() -> CIImage {
        var pixels = [Float](repeating:1, count:w*h*4)
        for y in 0..<h {
            for x in 0..<w {
                let offset = 4*(y*w+x)
                let stripe:Float = (x/6 + y/6) % 2 == 0 ? 0.35 : 1
                let lamp:Float = (x % 76 < 6 && y % 54 < 6) ? 4 : 0
                let u = Float(x)/Float(w), v = Float(y)/Float(h)
                if y < h/3 {
                    // Large, contiguous shadow and highlight patches pass
                    // through the mask's low-frequency base extraction.
                    let gray = Float(0.18 * pow(2.0, 10 * Double(u) - 5))
                    for i in 0..<3 { pixels[offset+i] = gray }
                    continue
                }
                pixels[offset] = stripe*u*u + lamp
                pixels[offset+1] = stripe*v*v + lamp
                pixels[offset+2] = stripe*(1-u)*(1-v) + lamp
            }
        }
        let buffer = pixels.withUnsafeBytes { Data($0) }
        return CIImage(bitmapData:buffer, bytesPerRow:w*16, size:size, format:.RGBAf, colorSpace:nil)
    }

    private static func checkData(_ renderer:FilmRenderer) throws -> FreeCurves {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.outputFormatting = [.sortedKeys]
        let early = try decoder.decode(Grade.self,from:Data(#"{"yellow":0.125,"couplers":1.9}"#.utf8))
        try check(early.advanced.filterScale == 1 && early.yellow == 0.125 && early.couplers == 1.9, "pre-advanced recipe")
        var legacy = Grade()
        legacy.advanced.redCurve[3] = 0.79
        legacy.advanced.postTint = -12
        legacy.pointCurves.enabled = true
        legacy.pointCurves.channels[2].insert(CurvePoint(x:0.62,y:0.68),at:1)
        let serialized = try encoder.encode(legacy)
        let loaded = try decoder.decode(Grade.self,from:serialized)
        try check(!String(decoding:serialized,as:UTF8.self).contains("opticsOverrides") && loaded == legacy && loaded.advanced.optics == .neutral, "legacy grade changed")
        var renewed = loaded
        renewed.advanced.optics.decode.enabled = true
        func parameters(_ g:Grade) -> [String:Any] { renderer.parameters(g,size:size,seed:42) }
        try check(NSDictionary(dictionary:parameters(loaded)).isEqual(to:parameters(renewed)), "identity curve changed engine input")
        renewed.advanced.optics.decode.channels[0].insert(CurvePoint(x:0.5,y:0.57),at:1)
        renewed.advanced.optics.nativeHue = true
        renewed.advanced.optics.maskEnabled = true
        renewed.advanced.optics.diffusion = .blackMist
        renewed.advanced.optics.lens = .swirl
        renewed.advanced.optics.leak = .band
        renewed.advanced.optics.leakSeed = 157
        let restored = try decoder.decode(Grade.self,from:encoder.encode(renewed))
        try check(restored == renewed && loaded.pointCurves == restored.pointCurves, "round-trip of optical settings")
        let curve = restored.advanced.optics.decode
        let samples = (parameters(restored)["scene_curve"] as? String ?? "").split(separator:",").compactMap{ Double($0) }
        try check(samples.count == 645 && samples[64] == 0.57 && samples[129+64] == 0.5, "native EV curve rows")
        renewed.advanced.optics.decode.channels[0][1].x = 0
        let invalid = try encoder.encode(renewed)
        try check((try? decoder.decode(Grade.self,from:invalid)) == nil, "overlapping points accepted")
        renewed.advanced.optics = .neutral
        try check(try encoder.encode(renewed) == serialized, "reset left changes in original grade")
        renewed.advanced.optics.filter = .red
        renewed.advanced.optics.maskEnabled = true
        renewed.advanced.optics.grainSoftness = 4
        renewed.advanced.grainOn = false
        renewed.advanced.printMode = "scan"
        let disabled = parameters(renewed)
        try check(disabled["camera_filter"] == nil && disabled["contrast_mask_active"] == nil && disabled["grain_softness_um"] == nil, "conditional parameters leaked")
        for (key,gate) in FilmGate.fixedApertures {
            renewed.advanced.formatPreset = key
            let mm = FilmGate.filmLength(renewed,size:CGSize(width:200,height:200))
            try check(mm == gate.short && FilmGate.filmLength(renewed,size:size) == gate.long, "physical format \(key)")
        }
        print("PASS optics migration, grade round-trip, neutral/off paths, invalid curves, film formats and 5 × 129 EV samples")
        return curve
    }

    static func run() throws {
        let renderer = FilmRenderer.shared
        try renderer.initialize()
        let curve = try checkData(renderer)
        let source = chart()
        func pixels(_ g:Grade, time:Double = 0.25) throws -> [Float] {
            try autoreleasepool {
                let frame = try renderer.render(source,grade:g,time:time,seed:42)
                try check(frame.extent == source.extent, "unexpected change of output size")
                var p = [Float](repeating:0,count:w*h*4)
                renderer.context.render(frame,toBitmap:&p,rowBytes:w*16,bounds:frame.extent,format:.RGBAf,colorSpace:renderer.linear)
                try check(p.allSatisfy { $0.isFinite }, "non-finite pixel")
                return p
            }
        }
        func different(_ name:String, _ a:[Float], _ b:[Float]) throws {
            var d = 0.0
            for i in a.indices where i % 4 != 3 { d += abs(Double(a[i])-Double(b[i])) }
            d /= Double(w*h*3)
            try check(d > 1e-7, "\(name) had no visible pixel response (\(d))")
            print("PASS optics \(name)  linear RGB MAE \(d)")
        }
        var base = Grade()
        base.grain = 0
        base.format = 16
        let reference = try pixels(base)
        for kind in DarkroomOptics.Diffusion.allCases where kind != .off {
            var g = base
            g.advanced.optics.diffusion = kind
            try different("diffusion \(kind.rawValue)", reference, pixels(g))
        }
        for kind in DarkroomOptics.Lens.allCases where kind != .off {
            var g = base
            g.advanced.optics.lens = kind
            try different("lens \(kind.rawValue)", reference, pixels(g))
        }
        for kind in DarkroomOptics.Leak.allCases where kind != .off {
            var g = base
            g.advanced.optics.leak = kind
            g.advanced.optics.leakSeed = 35
            let frame = try pixels(g)
            try different("leak \(kind.rawValue)", reference, frame)
            try check(try pixels(g,time:1000) == frame, "leak location changed between frames")
        }
        var g = base
        g.advanced.optics.edgeBurn = 2
        try different("edge burn", reference, pixels(g))
        g = base
        g.advanced.optics.decode = curve
        try different("scene curve", reference, pixels(g))
        g = base
        g.advanced.optics.maskEnabled = true
        try different("print contrast mask", reference, pixels(g))
        g = base
        g.advanced.optics.nativeHue = true
        try different("negative hue", reference, pixels(g))
        try check(try pixels(base) == reference, "native hue affected subsequent renders")
        g = base
        g.grain = 1
        g.format = 5.79
        let grain = try pixels(g)
        g.advanced.optics.grainSoftness = 16
        try different("grain softness", grain, pixels(g))
        g = base
        g.film = "cinestill_800t"
        let lamp = try pixels(g)
        g.advanced.optics.headroom = 0
        try different("halation headroom", lamp, pixels(g))
        guard let bw = renderer.stocks.first(where:{ !$0.isPrint && $0.monochrome && !$0.positive }) else {
            throw LabError(message:"Optics: monochrome film unavailable")
        }
        g = base
        g.film = bw.id
        g.paper = bw.printStock
        let silver = try pixels(g)
        g.advanced.optics.filter = .red
        try different("Wratten red", silver, pixels(g))
        for (id, _, _, _) in FilmGate.sizes {
            var gate = base
            gate.frameStyle = "negative"
            gate.advanced.edgeFormat = id
            let a = try renderer.render(source,grade:gate,time:0,seed:42)
            let b = try renderer.render(source,grade:gate,time:45,seed:42)
            try check(a.extent == b.extent && !a.extent.isEmpty, "unstable film gate " + id)
        }
        print("PASS optics render checks, stable leaks, isolated hue correction and \(FilmGate.sizes.count) film gates")
    }
}
