import Foundation

// SpektraLab 2.4.3's native camera, film and enlarger parameters. The model
// deliberately keeps these out of an older recipe until the user changes one.
struct DarkroomOptics: Codable, Equatable {
    static let neutral = DarkroomOptics()
    enum Diffusion: String, Codable, CaseIterable {
        case off, blackMist = "black_pro_mist", whiteMist = "pro_mist", glimmer = "glimmerglass", bloom = "cinebloom"
        var title: String {
            switch self {
            case .off: "关"
            case .blackMist: "黑柔"
            case .whiteMist: "白柔"
            case .glimmer: "闪柔"
            case .bloom: "晕柔"
            }
        }
    }
    enum Lens: String, Codable, CaseIterable {
        case off, swirl, petzval, vintage, toy
        var title: String {
            switch self {
            case .off: "关"
            case .swirl: "旋焦"
            case .petzval: "佩兹伐"
            case .vintage: "老镜"
            case .toy: "玩具镜"
            }
        }
        // Character settings in micrometres and radial scale, from upstream's
        // LensEdge.swift. Optical shape stays fixed as the amount is varied.
        func apply(amount: Double, to p: inout [String: Any]) {
            let a = min(1, max(0, amount))
            guard self != .off, a > 0 else { return }
            p["lens_aberrations_active"] = true
            switch self {
            case .off: return
            case .swirl:
                p["lens_field_curvature_um"] = 45 * a
                p["lens_astigmatism_um"] = 70 * a
                p["lens_coma_um"] = 25 * a
                p["lens_spherical_amount"] = 0.08 * a
            case .petzval:
                p["lens_field_curvature_um"] = 70 * a
                p["lens_astigmatism_um"] = 100 * a
                p["lens_field_exponent"] = 3.0
                p["lens_sharp_radius"] = 0.3
            case .vintage:
                p["lens_field_curvature_um"] = 25 * a
                p["lens_coma_um"] = 60 * a
                p["lens_spherical_amount"] = 0.2 * a
                p["lens_spherical_um"] = 80.0
            case .toy:
                p["lens_field_curvature_um"] = 35 * a
                p["lens_spherical_amount"] = 0.25 * a
                p["lens_spherical_um"] = 120.0
                p["lens_lateral_ca_r"] = 1.5 * a
                p["lens_lateral_ca_b"] = -1.5 * a
                p["lens_loca_um"] = 10 * a
            }
        }
    }
    enum Leak: String, Codable, CaseIterable {
        case off, auto, band, wash, spot
        var title: String {
            switch self {
            case .off: "关"
            case .auto: "自动"
            case .band: "光带"
            case .wash: "漫光"
            case .spot: "光斑"
            }
        }
    }
    enum Filter: String, Codable, CaseIterable {
        case off = "", yellow = "w8", yellowGreen = "w11", deepYellow = "w12", darkYellow = "w15"
        case orange = "w21", red = "w25", blue = "w47", green = "w58"
        var title: String {
            switch self {
            case .off: "无滤色镜"
            case .yellow: "黄 · 8"
            case .yellowGreen: "黄绿 · 11"
            case .deepYellow: "深黄 · 12"
            case .darkYellow: "深黄 · 15"
            case .orange: "橙 · 21"
            case .red: "红 · 25"
            case .blue: "蓝 · 47"
            case .green: "绿 · 58"
            }
        }
    }

    var diffusion = Diffusion.off
    var strength = 0.5
    var spread = 1.0
    var warmth = 0.0
    var lens = Lens.off
    var character = 1.0
    var filter = Filter.off
    var grainSoftness = 0.0
    var headroom = 4.0
    var leak = Leak.off
    var leakAmount = 1.0
    var edgeBurn = 0.0
    var leakSeed = 0
    var nativeHue = false
    var maskEnabled = false
    var maskHighlights = 1.5
    var maskShadows = 1.5
    var maskCore = 0.25
    var maskScale = 0.03
    var decode = FreeCurves()

    func apply(to p: inout [String: Any], grade g: Grade, stock: FilmStock?) {
        if diffusion != .off && strength > 0 {
            p["diffusion_filter_active"] = true
            p["diffusion_filter_family"] = diffusion.rawValue
            p["diffusion_filter_strength"] = min(2, strength)
            p["diffusion_filter_spatial_scale"] = min(4, max(0.25, spread))
            p["diffusion_filter_halo_warmth"] = min(1.5, max(-1.5, warmth))
        }
        lens.apply(amount: character, to: &p)
        if stock?.monochrome == true, filter != .off { p["camera_filter"] = filter.rawValue }
        if grainSoftness > 0 && g.advanced.grainOn { p["grain_softness_um"] = min(16, grainSoftness) }
        if headroom != 4 && (g.film == "cinestill_800t" || !g.advanced.antiHalation) {
            p["halation_headroom_ev"] = min(8, max(0, headroom))
        }
        if leak != .off || edgeBurn > 0 {
            if g.frameStyle != "negative" { p["overscan_format"] = "135" }
            p["leak_kind"] = leak.rawValue
            p["leak_amount"] = min(4, max(0, leakAmount))
            p["leak_edge"] = min(4, max(0, edgeBurn))
            p["leak_seed"] = min(2_147_483_647, max(0, leakSeed))
            // One exposure pattern per video, independent of film grain.
            p["leak_rate"] = 1.0
        }
        if maskEnabled, g.advanced.printEffects, g.advanced.printMode == "paper", stock?.positive != true {
            p["contrast_mask_active"] = true
            p["contrast_mask_highlights"] = min(3, max(0, maskHighlights))
            p["contrast_mask_shadows"] = min(3, max(0, maskShadows))
            p["contrast_mask_core"] = min(3, max(0, maskCore))
            p["contrast_mask_scale"] = min(0.12, max(0.002, maskScale))
        }
        if decode.enabled, let wire = DecodeCurveCache.shared.wire(decode) { p["scene_curve"] = wire }
    }
}

extension AdvancedGrade {
    var optics: DarkroomOptics {
        get { opticsOverrides ?? .neutral }
        set { opticsOverrides = newValue == .neutral ? nil : newValue }
    }
}

// Match the native camera's five 129-entry rows, sampled every 1/8 EV from
// -8 to +8. Cache the wire so a long export does no per-frame number formatting.
private final class DecodeCurveCache: @unchecked Sendable {
    static let shared = DecodeCurveCache()
    private let lock = NSLock()
    private var last: FreeCurves?
    private var encoded: String?

    func wire(_ curves: FreeCurves) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if curves == last { return encoded }
        last = curves
        guard curves.channels.contains(where: { $0.contains { $0.x != $0.y } }) else {
            encoded = nil
            return nil
        }
        var rows: [String] = []
        rows.reserveCapacity(645)
        for channel in curves.channels {
            let spline = FilmCurveSpline(channel)
            for i in 0...128 {
                let y = min(1, max(0, spline.at(Double(i) / 128)))
                // Use the Swift numeric representation (always a dot, including
                // on systems configured with a comma decimal separator).
                rows.append(String((y * 100_000).rounded() / 100_000))
            }
        }
        encoded = rows.joined(separator: ",")
        return encoded
    }
}
