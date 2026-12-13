import Foundation
import AVFoundation
import UIKit
import Combine

struct RecordingFile: Identifiable {
    var id: String { name }
    let name: String
    let url: URL
    let date: Date
    let sizeBytes: Int64
    let isLocked: Bool

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

/// 行车记录仪：后置摄像头分段循环录像 + 碰撞锁定。
///
/// 方向处理（横竖屏都支持）：
/// - 每段录像开始时，按当前界面方向设置 movieOutput 连接的 videoOrientation，
///   文件方向与录制时拿手机的方向一致。
/// - 录制中旋转屏幕不中断当前段（改连接方向会让当前文件方向错乱），
///   下一段自动用新方向；预览方向则实时跟随旋转。
/// - 切到首页/地图页不停止录像，CameraManager 是 App 级单例式对象。
final class CameraManager: NSObject, ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isSessionRunning = false
    @Published private(set) var recordings: [RecordingFile] = []
    @Published private(set) var errorMessage: String?
    @Published private(set) var segmentElapsedSeconds = 0
    @Published private(set) var permissionDenied = false

    let session = AVCaptureSession()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let sessionQueue = DispatchQueue(label: "ridedash.camera.session")
    private var isConfigured = false
    private var shouldContinueRecording = false
    private var currentFileName: String?
    private var segmentTimer: Timer?
    private var segmentStartDate: Date?

    /// 当前界面方向，由 RecorderView 在旋转时更新（@Published 驱动预览方向刷新）。
    @Published var interfaceOrientation: UIInterfaceOrientation = .landscapeRight

    private let segmentDuration: TimeInterval = 180 // 3 分钟一段
    private var lockedNames: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "lockedRecordings") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "lockedRecordings") }
    }
    private var capBytes: Int64 {
        let gb = UserDefaults.standard.double(forKey: "recorderCapGB")
        return Int64((gb > 0 ? gb : 4) * 1_000_000_000)
    }

    override init() {
        super.init()
        observeInterruptions()
        refreshRecordings()
    }

    // MARK: - 目录与列表

    var recordingsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func refreshRecordings() {
        let locked = lockedNames
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(
            at: recordingsDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey])) ?? []
        recordings = urls
            .filter { $0.pathExtension.lowercased() == "mov" }
            .map { url in
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
                return RecordingFile(
                    name: url.lastPathComponent,
                    url: url,
                    date: values?.creationDate ?? .distantPast,
                    sizeBytes: Int64(values?.fileSize ?? 0),
                    isLocked: locked.contains(url.lastPathComponent))
            }
            .sorted { $0.date > $1.date }
    }

    var totalSizeBytes: Int64 { recordings.reduce(0) { $0 + $1.sizeBytes } }

    // MARK: - 会话配置

    func configureAndStartSession() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            permissionDenied = false
            startSessionIfNeeded()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.permissionDenied = !granted
                    if granted { self?.startSessionIfNeeded() }
                    else { self?.errorMessage = "未授予摄像头权限，无法录制。请到系统设置里开启。" }
                }
            }
        default:
            permissionDenied = true
            errorMessage = "未授予摄像头权限，无法录制。请到系统设置里开启。"
        }
    }

    private func startSessionIfNeeded() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                self.configureSession()
            }
            if self.isConfigured, !self.session.isRunning {
                self.session.startRunning()
            }
            DispatchQueue.main.async {
                self.isSessionRunning = self.session.isRunning
            }
        }
    }

    /// 在 sessionQueue 上执行。
    private func configureSession() {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        // 1080p 优先，不可用时降级到 high。
        if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }

        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input) else {
            DispatchQueue.main.async { self.errorMessage = "找不到后置摄像头，无法录制。" }
            return
        }
        session.addInput(input)

        guard session.canAddOutput(movieOutput) else {
            DispatchQueue.main.async { self.errorMessage = "录像输出初始化失败。" }
            return
        }
        session.addOutput(movieOutput)
        isConfigured = true
    }

    /// 离开录像页且没在录制时停掉会话，省电也避免摄像头指示灯常亮。
    func stopSessionIfIdle() {
        guard !isRecording else { return }
        sessionQueue.async { [weak self] in
            guard let self, self.session.isRunning else { return }
            self.session.stopRunning()
            DispatchQueue.main.async { self.isSessionRunning = false }
        }
    }

    static func videoOrientation(for interface: UIInterfaceOrientation) -> AVCaptureVideoOrientation {
        switch interface {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        default: return .landscapeRight
        }
    }

    // MARK: - 录像控制

    func startRecording() {
        guard !isRecording else { return }
        configureAndStartSession()
        if availableCapacityBytes() < 300_000_000 {
            errorMessage = "存储空间不足（剩余不足 300MB），请清理后重试。"
            return
        }
        shouldContinueRecording = true
        startSegment()
    }

    func stopRecording() {
        shouldContinueRecording = false
        segmentTimer?.invalidate()
        segmentTimer = nil
        if movieOutput.isRecording {
            movieOutput.stopRecording()
        }
        isRecording = false
        segmentElapsedSeconds = 0
    }

    private func startSegment() {
        sessionQueue.async { [weak self] in
            guard let self, self.isConfigured else {
                DispatchQueue.main.async {
                    self?.errorMessage = "摄像头未就绪，请稍后再试。"
                    self?.shouldContinueRecording = false
                }
                return
            }
            // 上一段还没停完时重复 startRecording 会抛异常，快速连点启停时靠这句拦住。
            guard !self.movieOutput.isRecording else { return }
            if !self.session.isRunning { self.session.startRunning() }

            // 每段开始时按当前界面方向写入文件方向；段内旋转不改，避免方向错乱。
            if let connection = self.movieOutput.connection(with: .video),
               connection.isVideoOrientationSupported {
                connection.videoOrientation = Self.videoOrientation(for: self.interfaceOrientation)
            }
            if let connection = self.movieOutput.connection(with: .video),
               connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = .auto
            }

            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd_HHmmss"
            // 秒级时间戳同秒启停会撞名，加随机后缀避免覆盖上一段。
            let suffix = String(UUID().uuidString.prefix(8)).lowercased()
            let name = "segment_\(formatter.string(from: Date()))_\(suffix).mov"
            let url = self.recordingsDirectory.appendingPathComponent(name)
            self.currentFileName = name
            self.movieOutput.startRecording(to: url, recordingDelegate: self)

            DispatchQueue.main.async {
                self.isRecording = true
                self.errorMessage = nil
                self.segmentStartDate = Date()
                self.segmentElapsedSeconds = 0
                self.startSegmentTimer()
            }
        }
    }

    private func startSegmentTimer() {
        segmentTimer?.invalidate()
        segmentTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, let start = self.segmentStartDate else { return }
            self.segmentElapsedSeconds = Int(Date().timeIntervalSince(start))
            if Date().timeIntervalSince(start) >= self.segmentDuration, self.shouldContinueRecording {
                // 分段：停当前段，delegate 回调里自动开下一段。
                self.movieOutput.stopRecording()
            }
            if self.availableCapacityBytes() < 100_000_000 {
                self.errorMessage = "存储空间不足，已停止录制。"
                self.stopRecording()
            }
        }
    }

    // MARK: - 碰撞锁定与循环清理

    /// 锁定当前段和上一段，循环清理时跳过。
    func lockCurrentAndPrevious() {
        var locked = lockedNames
        if let current = currentFileName { locked.insert(current) }
        refreshRecordings()
        if let previous = recordings.first(where: { $0.name != currentFileName }) {
            locked.insert(previous.name)
        }
        lockedNames = locked
        refreshRecordings()
    }

    func toggleLock(_ file: RecordingFile) {
        var locked = lockedNames
        if locked.contains(file.name) { locked.remove(file.name) } else { locked.insert(file.name) }
        lockedNames = locked
        refreshRecordings()
    }

    func delete(_ file: RecordingFile) {
        guard file.name != currentFileName else {
            errorMessage = "正在录制的文件不能删除。"
            return
        }
        try? FileManager.default.removeItem(at: file.url)
        var locked = lockedNames
        locked.remove(file.name)
        lockedNames = locked
        refreshRecordings()
    }

    /// 超过容量上限时删最旧的未锁定文件（不删正在录的）。
    private func enforceStorageCap() {
        refreshRecordings()
        var total = totalSizeBytes
        let oldestFirst = recordings.sorted { $0.date < $1.date }
        for file in oldestFirst {
            if total <= capBytes { break }
            if file.isLocked || file.name == currentFileName { continue }
            try? FileManager.default.removeItem(at: file.url)
            total -= file.sizeBytes
        }
        refreshRecordings()
    }

    private func availableCapacityBytes() -> Int64 {
        let values = try? recordingsDirectory.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? Int64.max
    }

    // MARK: - 中断处理

    private func observeInterruptions() {
        let center = NotificationCenter.default
        center.addObserver(forName: .AVCaptureSessionWasInterrupted, object: session, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?.intValue
            self?.errorMessage = "录制被系统中断（原因 \(reason ?? -1)），恢复后将自动继续。"
        }
        center.addObserver(forName: .AVCaptureSessionInterruptionEnded, object: session, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.errorMessage = nil
            if self.shouldContinueRecording, !self.movieOutput.isRecording {
                self.startSegment()
            }
        }
        center.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.errorMessage = "摄像头运行出错，正在尝试恢复…"
            self.sessionQueue.async {
                if !self.session.isRunning { self.session.startRunning() }
            }
        }
    }
}

// MARK: - AVCaptureFileOutputRecordingDelegate

extension CameraManager: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput,
                    didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection],
                    error: Error?) {
        // error 非空但文件已写入（如被中断）时保留文件；空文件删掉。
        let size = (try? FileManager.default.attributesOfItem(atPath: outputFileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        if size == 0 {
            try? FileManager.default.removeItem(at: outputFileURL)
            if shouldContinueRecording {
                DispatchQueue.main.async { self.errorMessage = "录制异常，已自动恢复。" }
            }
        }
        DispatchQueue.main.async {
            self.enforceStorageCap()
            if self.shouldContinueRecording {
                if error != nil || size == 0 {
                    // 中断/异常后延迟再续，避免会话未恢复时反复建删空文件。
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        if self.shouldContinueRecording { self.startSegment() }
                    }
                } else {
                    self.startSegment()
                }
            } else {
                self.isRecording = false
                self.currentFileName = nil
                self.refreshRecordings()
            }
        }
    }
}
