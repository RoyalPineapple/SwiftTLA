import AVFoundation
@preconcurrency import AVPipeline
import Observation

@MainActor
@Observable
final class Camera {
    private var machine: CameraWorkflow
    private let capture = CameraCapture()
    private let movieOutput = AVCaptureMovieFileOutput()
    private var attempt = RecordingAttempt()
    private var recordingDelegate: RecordingDelegate?
    private var playbackObserver: NSObjectProtocol?
    private let directory: URL

    private(set) var roll: [URL]
    private(set) var selection: URL?
    private(set) var player: AVPlayer?
    var diagnostic: String?

    init() throws {
        machine = try CameraWorkflow.makeMachine()
        directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/SwiftTLA/camera")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])
        roll = try files.filter {
            ($0.pathExtension == "jpg" && $0.lastPathComponent.hasPrefix("snap-")) ||
            ($0.pathExtension == "mov" && $0.lastPathComponent.hasPrefix("recording-"))
        }.map { (url: $0, date: try $0.resourceValues(forKeys: [.creationDateKey]).creationDate ?? .distantPast) }
            .sorted { $0.date < $1.date }.map(\.url)
    }

    var session: AVCaptureSession { capture.session }
    var phase: CameraWorkflow.Phase { machine.state.phase }

    func isEnabled(_ action: CameraWorkflow.Action) -> Bool {
        (try? machine.isEnabled(action)) == true
    }

    func start() async throws {
        guard let device = AVCaptureDevice.default(for: .video) else { throw CameraError.noCamera }
        try await capture.configureAndStart(device: device, recordingOutput: movieOutput)
        try machine.send(.ready)
    }

    func takePhoto() async throws {
        try machine.send(.takePhoto)
        do {
            let data = try await capture.capturePhoto()
            let file = directory.appendingPathComponent("snap-\(UUID()).jpg")
            try data.write(to: file, options: .atomic)
            roll.append(file)
        } catch {
            try machine.send(.photoFinished)
            throw error
        }
        try machine.send(.photoFinished)
    }

    func record() throws {
        guard let id = attempt.begin() else { throw CameraError.recordingInProgress }
        do { try machine.send(.record) }
        catch { attempt.finish(id: id); throw error }

        let delegate = RecordingDelegate(owner: self, id: id)
        recordingDelegate = delegate
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("recording-\(id).mov")
        movieOutput.startRecording(to: file, recordingDelegate: delegate)
    }

    func stopRecording() throws {
        try machine.send(.stopRecording)
        movieOutput.stopRecording()
    }

    func cancelRecording() throws {
        try machine.send(.cancelRecording)
        movieOutput.stopRecording()
    }

    fileprivate func finishedRecording(id: UUID, file: URL, error: Error?) {
        guard attempt.finish(id: id) else { return }
        recordingDelegate = nil
        do {
            let saved = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool
            let outcome = try machine.finishRecording(fileWasWritten: error == nil || saved == true)
            if outcome == .recordingSucceeded {
                let destination = directory.appendingPathComponent(file.lastPathComponent)
                try FileManager.default.moveItem(at: file, to: destination)
                roll.append(destination)
            } else {
                if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
                if outcome == .recordingFailed { diagnostic = error?.localizedDescription }
            }
        } catch { diagnostic = error.localizedDescription }
    }

    func preview(_ file: URL) throws {
        try machine.send(.preview)
        selection = file
        guard file.pathExtension == "mov" else { return }
        let player = AVPlayer(url: file)
        self.player = player
        playbackObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem, queue: .main) { [weak self, weak player] _ in
            Task { @MainActor in
                guard let self, let player, self.player === player else { return }
                do { try self.closePreview() }
                catch { self.diagnostic = error.localizedDescription }
            }
        }
        player.play()
    }

    func closePreview() throws {
        try machine.send(.closePreview)
        if let playbackObserver { NotificationCenter.default.removeObserver(playbackObserver) }
        playbackObserver = nil
        player?.pause()
        player = nil
        selection = nil
    }

    func delete(_ file: URL) throws {
        if selection == file { try closePreview() }
        try FileManager.default.removeItem(at: file)
        roll.removeAll { $0 == file }
    }
}

private enum CameraError: LocalizedError {
    case noCamera, recordingInProgress
    var errorDescription: String? {
        switch self {
        case .noCamera: "No video camera is available."
        case .recordingInProgress: "A recording is already in progress."
        }
    }
}

private final class RecordingDelegate: NSObject, AVCaptureFileOutputRecordingDelegate {
    private weak var owner: Camera?
    private let id: UUID

    init(owner: Camera, id: UUID) {
        self.owner = owner
        self.id = id
    }

    func fileOutput(_: AVCaptureFileOutput, didFinishRecordingTo file: URL,
                    from _: [AVCaptureConnection], error: Error?) {
        Task { @MainActor in owner?.finishedRecording(id: id, file: file, error: error) }
    }
}
