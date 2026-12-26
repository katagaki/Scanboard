import SwiftUI
import AVFoundation
import UIKit
import Observation

// MARK: - Scanner View

struct ScannerView: View {

    /// True when the app was opened from the keyboard extension, so the user
    /// should head back to the host app after scanning.
    var showReturnHint: Bool = false

    @Environment(\.scenePhase) private var scenePhase

    @State private var session = AVCaptureSession()
    @State private var isScanning = false
    @State private var toastValue: String = ""
    @State private var toastVisible = false
    @State private var toastID = 0
    @State private var coordinator: ScannerCoordinator?
    @State private var showHistory = false
    @State private var historyStore = ScanHistoryStore.shared
    @State private var hasScannedSinceOpen = false

    var body: some View {
        ZStack {
            CameraPreviewView(session: session) { devicePoint in
                focus(at: devicePoint)
            }
            .ignoresSafeArea()

            // Cover the viewfinder whenever the scene isn't active so the
            // App Switcher snapshot never contains a camera frame
            if scenePhase != .active {
                Rectangle()
                    .fill(.black)
                    .ignoresSafeArea()
            }

            // Scan reticle
            if isScanning {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.glow, lineWidth: 3)
                    .shadow(color: .accent, radius: 2.0)
                    .shadow(color: .accent, radius: 5.0)
                    .frame(width: 260, height: 160)
                    .transition(.opacity)
            }

            // Back-to-keyboard hint, pointing at the system's top-left
            // back-to-previous-app breadcrumb
            if showReturnHint && hasScannedSinceOpen {
                VStack {
                    HStack {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.turn.left.up")
                                .font(.system(size: 12, weight: .bold))
                            Text("Scanner.TapToGoBack")
                                .font(.footnote.weight(.semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .glassEffect(.regular, in: .capsule)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // History button
            VStack {
                HStack {
                    Spacer()
                    Button {
                        showHistory = true
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 17, weight: .semibold))
                            .frame(width: 44, height: 44)
                    }
                    .glassEffect(.regular.interactive(), in: .circle)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                Spacer()
            }

            // Toast overlay
            VStack {
                Spacer()

                VStack(spacing: 8) {
                    Text(toastValue)
                        .font(.system(.title2, design: .monospaced, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)

                    Label("Scanner.CopiedToClipboard", systemImage: "checkmark.circle.fill")
                        .labelIconToTitleSpacing(4)
                        .font(.subheadline)
                        .foregroundStyle(.green)
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .glassEffect(.regular, in: .rect(cornerRadius: 20))
                .padding(.horizontal, 24)
                .padding(.bottom, 48)
            }
            .offset(y: toastVisible ? 0 : 200)
            .opacity(toastVisible ? 1 : 0)
            .animation(.spring(response: 0.35), value: toastVisible)
        }
        .task(id: toastID) {
            guard toastVisible else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            toastVisible = false
        }
        .onAppear {
            configureSession()
            startScanning()
        }
        .onDisappear {
            stopSession()
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background {
                hasScannedSinceOpen = false
            }
        }
        }
        .sheet(isPresented: $showHistory) {
            ScanHistorySheet(store: historyStore)
        }
        .onReceive(
            NotificationCenter.default.publisher(for: AVCaptureDevice.subjectAreaDidChangeNotification)
        ) { _ in
            resetFocus()
        }
    }

    // MARK: - Focus

    private var captureDevice: AVCaptureDevice? {
        (session.inputs.first as? AVCaptureDeviceInput)?.device
    }

    private func focus(at devicePoint: CGPoint) {
        guard let device = captureDevice else { return }
        do {
            try device.lockForConfiguration()
            if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.autoFocus) {
                device.focusPointOfInterest = devicePoint
                device.focusMode = .autoFocus
            }
            if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.autoExpose) {
                device.exposurePointOfInterest = devicePoint
                device.exposureMode = .autoExpose
            }
            // Return to continuous focus once the scene changes, so the
            // scanner doesn't stay locked on a stale focus distance
            device.isSubjectAreaChangeMonitoringEnabled = true
            device.unlockForConfiguration()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } catch {
            return
        }
    }

    private func resetFocus() {
        guard let device = captureDevice else { return }
        do {
            try device.lockForConfiguration()
            let center = CGPoint(x: 0.5, y: 0.5)
            if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusPointOfInterest = center
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposurePointOfInterest = center
                device.exposureMode = .continuousAutoExposure
            }
            device.isSubjectAreaChangeMonitoringEnabled = false
            device.unlockForConfiguration()
        } catch {
            return
        }
    }

    // MARK: - Session Setup

    private func configureSession() {
        guard coordinator == nil else { return }

        let coord = ScannerCoordinator { value in
            UIPasteboard.general.string = value
            UINotificationFeedbackGenerator().notificationOccurred(.success)

            historyStore.addScan(value)
            LiveActivityManager.updateLastScannedItem(value)

            toastValue = value
            toastVisible = true
            toastID += 1
            withAnimation(.spring(response: 0.35)) {
                hasScannedSinceOpen = true
            }
        }
        coordinator = coord

        let session = self.session
        session.beginConfiguration()
        session.sessionPreset = .high

        guard let device = AVCaptureDevice.default(for: .video) else {
            session.commitConfiguration()
            return
        }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                return
            }
            session.addInput(input)
        } catch {
            session.commitConfiguration()
            return
        }

        let metadataOutput = AVCaptureMetadataOutput()
        guard session.canAddOutput(metadataOutput) else {
            session.commitConfiguration()
            return
        }
        session.addOutput(metadataOutput)
        metadataOutput.setMetadataObjectsDelegate(coord, queue: .main)
        metadataOutput.metadataObjectTypes = metadataOutput.availableMetadataObjectTypes

        session.commitConfiguration()
    }

    private func startScanning() {
        isScanning = true
        let session = self.session
        if !session.isRunning {
            session.startRunning()
        }
    }

    private func stopSession() {
        isScanning = false
        let session = self.session
        if session.isRunning {
            session.stopRunning()
        }
    }
}

// MARK: - Coordinator

private final class ScannerCoordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {

    private let onScan: @MainActor (String) -> Void
    private var lastScannedValue: String?
    private var cooldownWorkItem: DispatchWorkItem?

    init(onScan: @escaping @MainActor (String) -> Void) {
        self.onScan = onScan
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        let values = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        guard let value = values.first(where: { !$0.isEmpty }) else { return }
        guard value != lastScannedValue else { return }

        lastScannedValue = value
        Task { @MainActor in onScan(value) }

        cooldownWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.lastScannedValue = nil
        }
        cooldownWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: item)
    }
}
