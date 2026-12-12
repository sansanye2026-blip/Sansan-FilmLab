import SwiftUI
import AVKit
import AppKit

struct HDRDisplayInfo:Equatable {
 var name="检测显示器…",current=1.0,potential=1.0,eligible=false
 var supported:Bool{eligible && potential>1.01}
 @MainActor static func read(_ screen:NSScreen?)->HDRDisplayInfo {
  guard let screen else{return HDRDisplayInfo()}
  return HDRDisplayInfo(name:screen.localizedName,current:Double(screen.maximumExtendedDynamicRangeColorComponentValue),potential:Double(screen.maximumPotentialExtendedDynamicRangeColorComponentValue),eligible:AVPlayer.eligibleForHDRPlayback)
 }
}
@MainActor final class HDRPlayerView:AVPlayerView {
 var report:((HDRDisplayInfo)->Void)?
 var tokens:[NSObjectProtocol]=[]
 override init(frame frameRect:NSRect){super.init(frame:frameRect)
  for name in [NSApplication.didChangeScreenParametersNotification,NSWindow.didChangeScreenNotification,AVPlayer.eligibleForHDRPlaybackDidChangeNotification] {
   tokens.append(NotificationCenter.default.addObserver(forName:name,object:nil,queue:.main){[weak self] _ in Task{@MainActor in self?.inspect()}})
  }
 }
 required init?(coder:NSCoder){fatalError("init(coder:) is not used")}
 override func viewDidMoveToWindow(){super.viewDidMoveToWindow();inspect()}
 func inspect(){let info=HDRDisplayInfo.read(window?.screen);Task{@MainActor [weak self] in self?.report?(info)}}
 deinit{for token in tokens{NotificationCenter.default.removeObserver(token)}}
}
struct PlayerSurface:NSViewRepresentable {
 @ObservedObject var store:LabStore
 func makeNSView(context:Context)->HDRPlayerView {
  let v=HDRPlayerView();v.player=store.player;v.controlsStyle = .none;v.videoGravity = .resizeAspect
  v.report={[weak store] info in guard let store,info != store.displayHDR else{return};let old=store.previewOutput;store.displayHDR=info;if old != store.previewOutput{store.rebuildPlayer()}}
  configure(v);return v
 }
 func updateNSView(_ v:HDRPlayerView,context:Context){if v.player !== store.player{v.player=store.player};configure(v)}
 func configure(_ v:HDRPlayerView){if #available(macOS 26.0,*){let high=store.previewOutput != "sdr";if high && v.preferredDisplayDynamicRange != .high{v.preferredDisplayDynamicRange = .high}else if !high && v.preferredDisplayDynamicRange != .standard{v.preferredDisplayDynamicRange = .standard}}}
}
extension LabStore {
 var previewOutput:String{nativeHDR && displayHDR.supported ? (grade.outputSpace=="hlg" ? "hlg":"pq"):"sdr"}
 var monitorLabel:String {
  if nativeHDR && !displayHDR.supported{return "HDR 不可用 · SDR 监看"}
  return previewOutput=="sdr" ? "SDR 监看":"原生 HDR · \(previewOutput.uppercased())"
 }
 func setHDRPreview(_ enabled:Bool){guard !isExporting else{return};nativeHDR=enabled;rebuildPlayer()}
}
extension FilmLabView {
 var hdrMonitorMenu:some View {
  Menu{
   Button("SDR 监看"){store.setHDRPreview(false)}
   Button("原生 HDR 监看"){store.setHDRPreview(true)}
   Divider()
   Text(store.displayHDR.name)
   Text(String(format:"当前亮度余量 %.2f× · 屏幕潜力 %.2f×",store.displayHDR.current,store.displayHDR.potential))
   Text("监看独立于导出，现有调色参数不变")
  }label:{Label(store.monitorLabel,systemImage:store.previewOutput=="sdr" ? "sun.max":"sparkles.tv")}.fixedSize().help("HDR 使用系统原生播放与屏幕色彩管理；不支持HDR的屏幕自动回退SDR")
 }
}
