import SwiftUI

extension LabStore {
    // Discrete choices are their own undo steps, including two choices made
    // within a single slider's history coalescing period.
    func opticalEdit(_ changeGrade: (inout Grade) -> Void) {
        var updated = grade
        changeGrade(&updated)
        lastHistory = .distantPast
        change(updated)
        lastHistory = .distantPast
    }

    func opticsChoice<T>(_ key: WritableKeyPath<DarkroomOptics,T>) -> Binding<T> {
        Binding(get:{ self.grade.advanced.optics[keyPath:key] },set:{ value in
            self.opticalEdit { $0.advanced.optics[keyPath:key]=value }
        })
    }
}

extension FilmLabView {
    var lensPanel: some View {
        section("02c", "镜头与漏光") {
            OpticalChoices(store:store)
        }.disabled(!store.grade.filmEnabled)
    }

    @ViewBuilder var printMaskPanel: some View {
        if store.renderer.stocks.first(where: { $0.id==store.grade.film })?.positive != true &&
            store.grade.advanced.printMode == "paper" {
            section("04", "印相影调") {
                PrintOptics(store:store)
            }.disabled(!store.grade.filmEnabled)
        }
    }
}

private struct OpticalChoices: View {
    @ObservedObject var store: LabStore
    private var here: DarkroomOptics { store.grade.advanced.optics }
    private var isMonochrome: Bool {
        store.renderer.stocks.first(where:{ $0.id==store.grade.film })?.monochrome == true
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if isMonochrome {
                Picker("镜前滤色",selection:store.opticsChoice(\.filter)) {
                    ForEach(DarkroomOptics.Filter.allCases,id:\.self){ Text($0.title).tag($0) }
                }
                Text("黑白胶片按滤色镜透过的光谱重新分配灰阶。")
                    .font(.system(size:10)).foregroundStyle(muted)
            }
            diffusion
            Divider().opacity(0.45)
            lens
            Divider().opacity(0.45)
            leak
        }.font(.system(size:11))
    }

    private var diffusion: some View {
        VStack(alignment:.leading,spacing:10) {
            opticalHeading("柔光镜",enabled:here.diffusion != .off || here.strength != 0.5 || here.spread != 1 || here.warmth != 0) {
                store.opticalEdit { g in
                    g.advanced.optics.diffusion = .off
                    g.advanced.optics.strength = 0.5
                    g.advanced.optics.spread = 1
                    g.advanced.optics.warmth = 0
                }
            }
            Picker("柔光镜",selection:store.opticsChoice(\.diffusion)) {
                ForEach(DarkroomOptics.Diffusion.allCases,id:\.self){ Text($0.title).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            if here.diffusion != .off {
                Picker("强度",selection:store.opticsChoice(\.strength)) {
                    Text("1/8").tag(0.125);Text("1/4").tag(0.25);Text("1/2").tag(0.5)
                    Text("1").tag(1.0);Text("2").tag(2.0)
                }.pickerStyle(.segmented)
                LabSlider(title:"扩散半径",value:store.binding(\.advanced.optics.spread),range:0.25...4,unit:"×",resetValue:1)
                LabSlider(title:"光晕冷暖",value:store.binding(\.advanced.optics.warmth),range: -1.5...1.5)
            }
        }
    }
    private var lens: some View {
        VStack(alignment:.leading,spacing:10) {
            opticalHeading("镜头像差",enabled:here.lens != .off || here.character != 1) {
                store.opticalEdit { g in
                    g.advanced.optics.lens = .off
                    g.advanced.optics.character = 1
                }
            }
            Picker("镜头像差",selection:store.opticsChoice(\.lens)) {
                ForEach(DarkroomOptics.Lens.allCases,id:\.self){ Text($0.title).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            if here.lens != .off {
                LabSlider(title:"像差强度",value:store.binding(\.advanced.optics.character),range:0...1,resetValue:1)
            }
        }
    }

    private var leak: some View {
        VStack(alignment:.leading,spacing:10) {
            opticalHeading("画面漏光",enabled:here.leak != .off || here.edgeBurn>0 || here.leakSeed != 0 || here.leakAmount != 1) {
                store.opticalEdit { g in
                    g.advanced.optics.leak = .off
                    g.advanced.optics.leakAmount = 1
                    g.advanced.optics.leakSeed = 0
                    g.advanced.optics.edgeBurn = 0
                }
            }
            Picker("画面漏光",selection:store.opticsChoice(\.leak)) {
                ForEach(DarkroomOptics.Leak.allCases,id:\.self){ Text($0.title).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            if here.leak != .off {
                LabSlider(title:"漏光强度",value:store.binding(\.advanced.optics.leakAmount),range:0...4,resetValue:1)
            }
            LabSlider(title:"边缘漏光",value:store.binding(\.advanced.optics.edgeBurn),range:0...4)
            if here.leak != .off || here.edgeBurn>0 {
                HStack {
                    Button { store.opticalEdit { $0.advanced.optics.leakSeed=Int.random(in:1...2_147_483_646) } }
                    label:{ Label("换个位置",systemImage:"shuffle") }.buttonStyle(.borderless)
                    Spacer()
                    Text("整条素材位置固定").font(.system(size:10)).foregroundStyle(muted)
                }
            }
        }
    }
}

private struct PrintOptics: View {
    @ObservedObject var store: LabStore
    private var here: DarkroomOptics { store.grade.advanced.optics }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if store.renderer.stocks.first(where:{ $0.id==store.grade.film })?.monochrome != true {
                Toggle("新版负片色相校正",isOn:store.opticsChoice(\.nativeHue))
                    .help("启用新版引擎的彩色负片校正。旧配方保持原来的色相。")
            }
            HStack {
                Toggle("影调蒙版",isOn:store.opticsChoice(\.maskEnabled))
                    .disabled(!store.grade.advanced.printEffects)
                Spacer()
                Button {
                    store.opticalEdit { g in
                        g.advanced.optics.maskEnabled=false
                        g.advanced.optics.maskHighlights=1.5
                        g.advanced.optics.maskShadows=1.5
                        g.advanced.optics.maskCore=0.25
                        g.advanced.optics.maskScale=0.03
                    }
                } label: { Image(systemName:"arrow.counterclockwise") }
                    .buttonStyle(.borderless).help("重置印相影调蒙版")
            }
            if !store.grade.advanced.printEffects {
                Text("开启「印相效果」后可使用影调蒙版。").foregroundStyle(muted)
            } else if here.maskEnabled {
                LabSlider(title:"压低高光",value:store.binding(\.advanced.optics.maskHighlights),range:0...3,unit:"EV",resetValue:1.5)
                LabSlider(title:"提亮阴影",value:store.binding(\.advanced.optics.maskShadows),range:0...3,unit:"EV",resetValue:1.5)
                LabSlider(title:"中灰保护",value:store.binding(\.advanced.optics.maskCore),range:0...3,unit:"EV",resetValue:0.25)
                LabSlider(title:"柔化范围",value:store.binding(\.advanced.optics.maskScale),range:0.002...0.12,digits:3,resetValue:0.03)
            }
        }.font(.system(size:11)).toggleStyle(.switch).controlSize(.mini)
    }
}

private func opticalHeading(_ title:String,enabled:Bool,reset:@escaping ()->Void) -> some View {
    HStack {
        Text(title).font(.system(size:11,weight:.medium))
        Spacer()
        Button(action:reset) { Image(systemName:"arrow.counterclockwise").frame(width:18,height:16) }
            .buttonStyle(.borderless).disabled(!enabled)
            .help("重置"+title).accessibilityLabel("重置"+title)
    }
}
