import SwiftUI
import AVFoundation
import AVKit
import UIKit

/// 行车记录仪页：预览、录制控制、录像列表。横竖屏均可用，
/// 旋转时预览方向实时跟随，录像不中断（当前段保持原方向，下一段用新方向）。
struct RecorderView: View {
    var isActive: Bool = false
    @EnvironmentObject private var cameraManager: CameraManager
    @State private var playingFile: RecordingFile?

    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            Group {
                if isLandscape {
                    HStack(spacing: 14) {
                        previewAndControls
                            .frame(width: geo.size.width * 0.58)
                        recordingsList
                    }
                } else {
                    VStack(spacing: 14) {
                        previewAndControls
                            .frame(height: geo.size.height * 0.52)
                        recordingsList
                    }
                }
            }
            .padding(14)
        }
        .onAppear {
            // ZStack 保活时 onAppear 在启动就会触发，只有真正切到录像页才启动摄像头，
            // 避免一打开 App 就弹摄像头权限、指示灯常亮。
            if isActive { activate() }
        }
        .onChange(of: isActive) { active in
            if active {
                activate()
            } else {
                cameraManager.stopSessionIfIdle()
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIDevice.orientationDidChangeNotification)) { _ in
            syncOrientation()
        }
        .sheet(item: $playingFile) { file in
            PlayerView(url: file.url)
                .ignoresSafeArea()
        }
    }

    private func activate() {
        // 不开这个，orientationDidChangeNotification 不保证触发，旋转后预览方向会过期。
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        cameraManager.configureAndStartSession()
        cameraManager.refreshRecordings()
        syncOrientation()
    }

    private func syncOrientation() {
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            let orientation = scene.interfaceOrientation
            if orientation != .unknown {
                cameraManager.interfaceOrientation = orientation
            }
        }
    }

    // MARK: - 预览与控制

    private var previewAndControls: some View {
        VStack(spacing: 12) {
            ZStack(alignment: .topLeading) {
                CameraPreview(session: cameraManager.session,
                              orientation: cameraManager.interfaceOrientation)
                    .cornerRadius(16)
                if cameraManager.isRecording {
                    HStack(spacing: 8) {
                        Circle().fill(Color.red).frame(width: 16, height: 16)
                        Text("录制中 \(elapsedText)")
                            .font(.system(size: 20, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Color.black.opacity(0.55))
                    .cornerRadius(12)
                    .padding(12)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let error = cameraManager.errorMessage {
                Text(error)
                    .font(.system(size: 17))
                    .foregroundColor(.orange)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 14) {
                Button {
                    if cameraManager.isRecording {
                        cameraManager.stopRecording()
                    } else {
                        cameraManager.startRecording()
                    }
                } label: {
                    Label(cameraManager.isRecording ? "停止录制" : "开始录制",
                          systemImage: cameraManager.isRecording ? "stop.fill" : "record.circle")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .background(cameraManager.isRecording ? Color.red : Color.green.opacity(0.85))
                        .cornerRadius(16)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("已用 \(ByteCountFormatter.string(fromByteCount: cameraManager.totalSizeBytes, countStyle: .file))")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(.white)
                    Text("3 分钟一段 · 循环覆盖")
                        .font(.system(size: 14))
                        .foregroundColor(.gray)
                }
            }
        }
    }

    private var elapsedText: String {
        let s = cameraManager.segmentElapsedSeconds
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    // MARK: - 录像列表

    private var recordingsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("录像文件")
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(.white)
            if cameraManager.recordings.isEmpty {
                Spacer()
                Text("暂无录像。点「开始录制」后，\n每 3 分钟自动存一段；\n碰撞时当前和上一段会被锁定，\n不会被循环覆盖。")
                    .font(.system(size: 18))
                    .foregroundColor(.gray)
                Spacer()
            } else {
                List {
                    ForEach(cameraManager.recordings) { file in
                        HStack(spacing: 12) {
                            Button {
                                playingFile = file
                            } label: {
                                Image(systemName: "play.circle.fill")
                                    .font(.system(size: 38))
                                    .foregroundColor(.green)
                                    .frame(minWidth: 56, minHeight: 56)
                            }
                            .buttonStyle(.borderless)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(file.date, format: .dateTime.month().day().hour().minute())
                                        .font(.system(size: 18, weight: .medium))
                                        .foregroundColor(.white)
                                    if file.isLocked {
                                        Label("已锁定", systemImage: "lock.fill")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(.yellow)
                                    }
                                }
                                Text(file.sizeText)
                                    .font(.system(size: 15))
                                    .foregroundColor(.gray)
                            }
                            Spacer()
                            Button {
                                cameraManager.toggleLock(file)
                            } label: {
                                Image(systemName: file.isLocked ? "lock.open" : "lock")
                                    .font(.system(size: 22))
                                    .foregroundColor(.white)
                                    .frame(minWidth: 52, minHeight: 52)
                            }
                            .buttonStyle(.borderless)
                            Button(role: .destructive) {
                                cameraManager.delete(file)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 22))
                                    .foregroundColor(.red)
                                    .frame(minWidth: 52, minHeight: 52)
                            }
                            .buttonStyle(.borderless)
                        }
                        .listRowBackground(Color(white: 0.12))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - 相机预览

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    var orientation: UIInterfaceOrientation

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        if let connection = uiView.previewLayer.connection,
           connection.isVideoOrientationSupported {
            connection.videoOrientation = CameraManager.videoOrientation(for: orientation)
        }
    }

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer {
            // swiftlint:disable:next force_cast
            layer as! AVCaptureVideoPreviewLayer
        }
    }
}

// MARK: - 播放器

struct PlayerView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = AVPlayer(url: url)
        controller.player?.play()
        return controller
    }
    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {}
}
