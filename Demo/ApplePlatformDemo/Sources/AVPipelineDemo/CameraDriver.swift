import AVFoundation
@preconcurrency import AVPipeline

// Carries out each output of the camera's machine with AVFoundation, and sends the result back as the next action.

@MainActor
final class CameraDriver {
    typealias EventSender = @MainActor (CameraWorkflow.Action) throws -> Void
    private let output = AVCaptureMovieFileOutput()
    private let media: CameraMedia
    private var playbackObserver: NSObjectProtocol?
    private let send: EventSender
    private var recordings: [Int: Recording] = [:]

    init(media: CameraMedia, send: @escaping EventSender) {
        self.media = media
        self.send = send
    }

    /// Does the work one request of the camera's machine asks for.
    func perform(_ effect: CameraWorkflow.Output) {
        switch effect {
        case .startCapture: startCapture()
        case .capturePhoto: capturePhoto()
        case .showPreview(let item): showPreview(item: item)
        case .dismissPreview: dismissPreview()
        case .removeItem(let item): removeItem(item: item)
        case .startWriter(let attempt): startWriter(attempt: attempt)
        case .stopWriter(let attempt): stopWriter(attempt: attempt)
        case .keepClip(let attempt): keepClip(attempt: attempt)
        case .discardClip(let attempt): discardClip(attempt: attempt)
        }
    }

    func startCapture() {
        Task {
            do {
                guard let device = AVCaptureDevice.default(for: .video) else { throw CameraCaptureError.noDevice }
                try await media.capture.configureAndStart(device: device, recordingOutput: output)
            } catch {
                media.diagnostic = error.localizedDescription
                report(.startFailed)
                return
            }
            report(.ready)
        }
    }

    func capturePhoto() {
        Task {
            do {
                let data = try await media.capture.capturePhoto()
                let file = media.directory.appendingPathComponent("snap-\(UUID()).jpg")
                try data.write(to: file, options: .atomic)
                media.add(file)
            } catch {
                media.diagnostic = error.localizedDescription
                report(.photoFailed)
                return
            }
            report(.photoFinished)
        }
    }

    func showPreview(item: Int) {
        guard let file = media.roll.first(where: { $0.id == item })?.file else {
            report(.closePreview)
            return
        }
        media.selection = file
        guard file.pathExtension == "mov" else { return }
        let player = AVPlayer(url: file)
        media.player = player
        playbackObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem, queue: .main) { [weak self, weak player] _ in
            Task { @MainActor in
                guard let player else { return }
                self?.playbackEnded(player)
            }
        }
        player.play()
    }

    func playbackEnded(_ player: AVPlayer) {
        // Check the player and dispatch in the same main actor turn.
        guard media.player === player else { return }
        deliver(.closePreview)
    }

    func dismissPreview() {
        if let playbackObserver { NotificationCenter.default.removeObserver(playbackObserver) }
        playbackObserver = nil
        media.player?.pause()
        media.player = nil
        media.selection = nil
    }

    func removeItem(item: Int) {
        do { try media.remove(item) }
        catch { media.diagnostic = error.localizedDescription }
    }

    private struct Recording {
        let file: URL
        let delegate: RecordingDelegate
    }

    func startWriter(attempt: Int) {
        let delegate = RecordingDelegate(owner: self, attempt: attempt)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("recording-\(UUID()).mov")
        recordings[attempt] = Recording(file: file, delegate: delegate)
        output.startRecording(to: file, recordingDelegate: delegate)
    }

    func stopWriter(attempt: Int) {
        guard recordings[attempt] != nil else { return }
        output.stopRecording()
    }

    func keepClip(attempt: Int) {
        guard let recording = recordings.removeValue(forKey: attempt) else {
            report(.saveCompleted(attempt: attempt, outcome: .failed))
            return
        }
        let destination = media.directory.appendingPathComponent(recording.file.lastPathComponent)
        do {
            try FileManager.default.moveItem(at: recording.file, to: destination)
            media.add(destination)
            report(.saveCompleted(attempt: attempt, outcome: .succeeded))
        } catch {
            media.diagnostic = "Could not save \(recording.file.path): \(error.localizedDescription)"
            report(.saveCompleted(attempt: attempt, outcome: .failed))
        }
    }

    func discardClip(attempt: Int) {
        guard let file = recordings.removeValue(forKey: attempt)?.file else {
            report(.discardCompleted(attempt: attempt, outcome: .failed))
            return
        }
        do { try FileManager.default.removeItem(at: file) }
        catch let error as CocoaError where error.code == .fileNoSuchFile {
            // A failed writer may never have created the temporary file.
        } catch {
            media.diagnostic = "Could not remove \(file.path): \(error.localizedDescription)"
            report(.discardCompleted(attempt: attempt, outcome: .failed))
            return
        }
        report(.discardCompleted(attempt: attempt, outcome: .succeeded))
    }

    fileprivate func finished(attempt: Int, error: Error?) {
        guard recordings[attempt] != nil else { return }
        let usable = error == nil || (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
        if let error, !usable { media.diagnostic = error.localizedDescription }
        deliver(usable ? .writerFinished(attempt: attempt) : .writerFailed(attempt: attempt))
    }

    private func report(_ event: CameraWorkflow.Action) {
        Task { @MainActor in deliver(event) }
    }

    private func deliver(_ event: CameraWorkflow.Action) {
        do { try send(event) }
        catch { media.diagnostic = "\(event): \(error)" }
    }
}

private final class RecordingDelegate: NSObject, AVCaptureFileOutputRecordingDelegate {
    private weak var owner: CameraDriver?
    private let attempt: Int

    init(owner: CameraDriver, attempt: Int) { self.owner = owner; self.attempt = attempt }

    func fileOutput(_: AVCaptureFileOutput, didFinishRecordingTo _: URL, from _: [AVCaptureConnection], error: Error?) {
        Task { @MainActor in owner?.finished(attempt: attempt, error: error) }
    }
}
