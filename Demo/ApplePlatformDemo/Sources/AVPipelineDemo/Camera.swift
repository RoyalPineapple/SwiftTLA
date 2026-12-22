import AVFoundation
@preconcurrency import AVPipeline
import Observation
import SwiftTLA

// Connects the app to the camera's machine. `Camera` holds the session and passes each output to `CameraDriver`;
// `CameraMedia` keeps the photos and clips on disk.

@MainActor
final class Camera {
    let media: CameraMedia
    private let workflow: MachineSession<CameraWorkflow.Machine>

    init() throws {
        let media = try CameraMedia()
        let callbacks = CameraCallbacks()
        self.media = media
        let driver = CameraDriver(media: media, send: callbacks.send)
        workflow = try CameraWorkflow.Machine.live()
            .connect { effect, _ in driver.perform(effect) }
        callbacks.camera = self
    }

    var phase: CameraWorkflow.Phase { workflow.machine.state.phase }
    func isEnabled(_ action: CameraWorkflow.Action) -> Bool { (try? workflow.machine.isEnabled(action)) == true }
    func send(_ action: CameraWorkflow.Action) throws { try workflow.send(action) }
}

@MainActor
private final class CameraCallbacks {
    weak var camera: Camera?

    func send(_ action: CameraWorkflow.Action) throws {
        guard let camera else { throw CancellationError() }
        try camera.send(action)
    }
}

/// The roll owns file URLs and gives each item a stable ID for the lifetime of the machine.
@MainActor
@Observable
final class CameraMedia {
    struct Item: Identifiable {
        let id: Int
        let file: URL
    }

    let capture = CameraCapture()
    let directory: URL
    private(set) var roll: [Item] = []
    private var nextID = 1
    var selection: URL?
    var player: AVPlayer?
    var diagnostic: String?

    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/SwiftTLA/camera")) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])
        for item in try files.filter({
            ($0.pathExtension == "jpg" && $0.lastPathComponent.hasPrefix("snap-")) ||
            ($0.pathExtension == "mov" && $0.lastPathComponent.hasPrefix("recording-"))
        }).map({ (file: $0, date: try $0.resourceValues(forKeys: [.creationDateKey]).creationDate ?? .distantPast) })
            .sorted(by: { $0.date < $1.date }) {
            add(item.file)
        }
    }

    func add(_ file: URL) {
        roll.append(Item(id: nextID, file: file))
        nextID += 1
    }

    func remove(_ id: Int) throws {
        guard let index = roll.firstIndex(where: { $0.id == id }) else { return }
        try FileManager.default.removeItem(at: roll[index].file)
        roll.remove(at: index)
    }
}
