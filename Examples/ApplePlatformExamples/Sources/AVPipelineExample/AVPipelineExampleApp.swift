import AVFoundation
import AVKit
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
                do { try await camera.start() }
                catch { camera.diagnostic = error.localizedDescription }
            } catch { startupError = error.localizedDescription }
        }
    }
}

private struct CameraView: View {
    let camera: Camera
    @State private var pendingDeletion: URL?

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if let player = camera.player {
                    VideoPlayer(player: player)
                } else if let file = camera.selection, let photo = NSImage(contentsOf: file) {
                    Image(nsImage: photo).resizable().scaledToFit()
                } else {
                    CameraPreview(session: camera.session)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)

            if !camera.roll.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack {
                        ForEach(camera.roll, id: \.self) { file in
                            Button { perform { try camera.preview(file) } } label: { Thumbnail(file: file) }
                                .buttonStyle(.plain)
                                .disabled(!camera.isEnabled(.preview))
                                .contextMenu {
                                    Button("Delete…", role: .destructive) { pendingDeletion = file }
                                }
                        }
                    }
                    .padding(8)
                }
                .frame(height: 76)
            }
            controls.padding()
            if let message = camera.diagnostic {
                Text(message).foregroundStyle(.secondary).textSelection(.enabled).padding(.bottom)
            }
        }
        .confirmationDialog("Delete this item from the camera roll?", isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            presenting: pendingDeletion) { file in
            Button("Delete", role: .destructive) { perform { try camera.delete(file) } }
        }
    }

    private var controls: some View {
        HStack {
            if camera.isEnabled(.closePreview) {
                Button("Back to Camera", systemImage: "camera") { perform(camera.closePreview) }
            } else if camera.isEnabled(.stopRecording) {
                Button("Stop and Save", systemImage: "stop.fill") { perform(camera.stopRecording) }
                    .buttonStyle(.borderedProminent)
                Button("Discard Recording", role: .destructive) { perform(camera.cancelRecording) }
            } else {
                Button("Take Photo", systemImage: "camera") {
                    Task {
                        do { try await camera.takePhoto() }
                        catch { camera.diagnostic = error.localizedDescription }
                    }
                }
                .disabled(!camera.isEnabled(.takePhoto))
                Button("Record Video", systemImage: "record.circle") { perform(camera.record) }
                    .disabled(!camera.isEnabled(.record))
            }
            Spacer()
            Text(status).foregroundStyle(.secondary)
        }
    }

    private var status: String {
        switch camera.phase {
        case .starting: "Starting camera…"
        case .live: "Live"
        case .takingPhoto: "Capturing photo…"
        case .recording: "Recording"
        case .stopping: "Saving clip…"
        case .cancelling: "Discarding clip…"
        case .reviewing: "Preview"
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action(); camera.diagnostic = nil }
        catch { camera.diagnostic = error.localizedDescription }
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
