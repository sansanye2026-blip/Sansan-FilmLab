import SwiftUI
import AppKit

struct FilmLabApp:App {
 var body:some Scene {
  Window("Sansan FilmLab",id:"main") {FilmLabView()}
   .defaultSize(width:1380,height:900)
   .commands {CommandGroup(replacing:.newItem){};CommandGroup(replacing:.appInfo){Button("关于 Sansan FilmLab"){NSApplication.shared.orderFrontStandardAboutPanel(options:[.applicationName:"Sansan FilmLab",.applicationVersion:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0.6.0",.credits:NSAttributedString(string:"SpektraLab / spektrafilm · GPL-3.0-or-later")])}}}
 }
}
@main struct Entry {
 static func main() {
  if CommandLine.arguments.contains("--verify-studio") {
   Task {await StudioVerification.run()}
   RunLoop.main.run()
  } else if CommandLine.arguments.contains("--verify-preview") {
   Task {await PreviewVerification.run()}
   RunLoop.main.run()
  } else if CommandLine.arguments.contains("--verify-v8") {
   Task {await VerificationV8.run()}
   RunLoop.main.run()
  } else if CommandLine.arguments.contains("--verify-v7") {
   Task {await VerificationV7.run()}
   RunLoop.main.run()
  } else if CommandLine.arguments.contains("--verify-v5") {
   Task {await VerificationV5.run()}
   RunLoop.main.run()
  } else if CommandLine.arguments.contains("--verify-v4") {
   Task {await VerificationV4.run()}
   RunLoop.main.run()
  } else if CommandLine.arguments.contains("--verify-v3") {
   Task {await VerificationV3.run()}
   RunLoop.main.run()
  } else if CommandLine.arguments.contains("--verify-v2") {
   Task {await VerificationV2.run()}
   RunLoop.main.run()
  } else if CommandLine.arguments.contains("--selftest") {
   Task { await SelfTest.run() }
   RunLoop.main.run()
  } else {
   NSApplication.shared.setActivationPolicy(.regular)
   FilmLabApp.main()
  }
 }
}
