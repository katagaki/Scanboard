import ExtensionKit
import LockedCameraCapture
import SwiftUI

@main
struct ScanboardCameraCaptureExtension: LockedCameraCaptureExtension {
    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { _ in
            CaptureView()
        }
    }
}
