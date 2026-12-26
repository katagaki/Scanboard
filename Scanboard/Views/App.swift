import AVFoundation
import SwiftUI

@main
struct ScanboardApp: App {

    @State private var showScanner = false
    @State private var openedFromKeyboard = false

    @Environment(\.scenePhase) private var scenePhase

#if DEBUG
    private func loadRocketSimConnect() {
        guard (Bundle(path: "/Applications/RocketSim.app/Contents/Frameworks/RocketSimConnectLinker.nocache.framework")?.load() == true) else {
            print("Failed to load linker framework")
            return
        }
        print("RocketSim Connect successfully linked")
    }

    init() {
        loadRocketSimConnect()
    }
#endif

    var body: some Scene {
        WindowGroup {
            ContentView(showScanner: $showScanner, openedFromKeyboard: openedFromKeyboard)
                .onOpenURL { url in
                    if url.scheme == "scanboard" && url.host == "scan" {
                        showScanner = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
                        openedFromKeyboard = true
                    }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .background {
                        openedFromKeyboard = false
                    }
                }
                .task {
                    LiveActivityManager.startActivity()
                }
        }
    }
}
