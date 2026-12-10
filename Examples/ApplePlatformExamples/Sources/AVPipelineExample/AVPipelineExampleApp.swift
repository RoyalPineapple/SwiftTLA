import AVFoundation
import AVKit
import AVPipeline
import SwiftUI

@main
struct CameraApp: App {
    var body: some Scene {
        Window("Camera", id: "camera") { CameraWindow() }
    }
}

private struct CameraWindow: View {
    @State private var camera: Camera?
    @State private var startupError: String?

    var body: some View {
        Group {
            if let camera {
                CameraView(camera: camera)
            } else if let startupError {
                ContentUnavailableView("Camera unavailable", systemImage: "camera",
                                       description: Text(startupError))
            } else {
                ProgressView("Opening camera…")
            }
        }
        .frame(minWidth: 640, minHeight: 480)
        .task {
            guard camera == nil else { return }
            do {
                let camera = try Camera()
                self.camera = camera
                do { try camera.send(.start) }
                catch { camera.media.diagnostic = error.localizedDescription }
            } catch { startupError = error.localizedDescription }
        }
    }
}

private struct CameraView: View {
    let camera: Camera
    @State private var pendingDeletion: CameraMedia.Item?

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if let player = camera.media.player {
                    MoviePlayer(player: player)
                } else if let file = camera.media.selection, let photo = NSImage(contentsOf: file) {
                    Image(nsImage: photo).resizable().scaledToFit()
                } else {
                    CameraPreview(session: camera.media.capture.session)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)

            if !camera.media.roll.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack {
                        ForEach(camera.media.roll) { item in
                            Button { send(.preview(item: item.id)) } label: { Thumbnail(file: item.file) }
                                .buttonStyle(.plain)
                                .disabled(!camera.isEnabled(.preview(item: item.id)))
                                .contextMenu {
                                    Button("Delete…", role: .destructive) { pendingDeletion = item }
                                        .disabled(!camera.isEnabled(.deleteItem(item: item.id)))
                                }
                        }
                    }
                    .padding(8)
                }
                .frame(height: 76)
            }
            controls.padding()
            if let message = camera.media.diagnostic {
                Text(message).foregroundStyle(.secondary).textSelection(.enabled).padding(.bottom)
            }
        }
        .confirmationDialog("Delete this item from the camera roll?", isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            presenting: pendingDeletion) { item in
            Button("Delete", role: .destructive) { send(.deleteItem(item: item.id)) }
        }
    }

    private var controls: some View {
        HStack {
            if camera.isEnabled(.start) {
                Button("Start Camera") { send(.start) }
            } else if camera.isEnabled(.closePreview) {
                Button("Back to Camera", systemImage: "camera") { send(.closePreview) }
            } else if camera.isEnabled(.stopRecording) {
                Button("Stop and Save", systemImage: "stop.fill") { send(.stopRecording) }
                    .buttonStyle(.borderedProminent)
                Button("Discard Recording", role: .destructive) { send(.cancelRecording) }
            } else {
                Button("Take Photo", systemImage: "camera") {
                    send(.takePhoto)
                }
                .disabled(!camera.isEnabled(.takePhoto))
                Button("Record Video", systemImage: "record.circle") { send(.record) }
                    .disabled(!camera.isEnabled(.record))
            }
            Spacer()
            if let light = statusLight {
                Circle().fill(light).frame(width: 9, height: 9)
                    .accessibilityHidden(true)
            }
            Text(status).foregroundStyle(.secondary)
        }
    }

    /// A green light while the camera is live, red while it records, and none otherwise.
    private var statusLight: Color? {
        switch camera.phase {
        case .live: .green
        case .recording: .red
        default: nil
        }
    }

    private var status: String {
        switch camera.phase {
        case .starting, .opening: "Starting camera…"
        case .live: "Live"
        case .takingPhoto: "Capturing photo…"
        case .recording: "Recording"
        case .stopping: "Stopping recording…"
        case .saving: "Saving clip…"
        case .cancelling: "Stopping recording…"
        case .discarding: "Discarding clip…"
        case .reviewing: "Preview"
        }
    }

    private func send(_ action: CameraWorkflow.Action) {
        do { camera.media.diagnostic = nil; try camera.send(action) }
        catch { camera.media.diagnostic = error.localizedDescription }
    }
}

private struct Thumbnail: View {
    let file: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().scaledToFill() }
            else { Image(systemName: file.pathExtension == "mov" ? "film" : "photo") }
        }
        .frame(width: 80, height: 56)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .accessibilityLabel("Preview \(file.lastPathComponent)")
        .task(id: file) {
            if file.pathExtension == "jpg" { image = NSImage(contentsOf: file); return }
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 160, height: 112)
            if let frame = try? await generator.image(at: .zero) {
                image = NSImage(cgImage: frame.image, size: .zero)
            }
        }
    }
}

/// Plays a recorded movie in AppKit's player view.
///
/// SwiftUI's `VideoPlayer` aborts in a SwiftPM executable that is not an app bundle: its generic view
/// cannot resolve the superclass `AVPlayerView`. Wrapping `AVPlayerView` directly avoids that.
private struct MoviePlayer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspect
        view.layer = preview
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
