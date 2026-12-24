import AVFoundation

// The AVFoundation side of the camera: an actor that owns the capture session, starts it, and takes photos.

private final class CameraPhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    weak var capture: CameraCapture?

    func photoOutput(_: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        Task { await capture?.didCapture(photo, error) }
    }
}

/// AVFoundation session ownership for a `CameraWorkflow` effect boundary.
public actor CameraCapture {
    public nonisolated(unsafe) let session = AVCaptureSession()
    private let photoDelegate = CameraPhotoDelegate()
    private let photoOutput = AVCapturePhotoOutput()
    private var photoContinuation: CheckedContinuation<Data, Error>?

    public init() {
        photoDelegate.capture = self
    }

    public func configureAndStart(
        device: AVCaptureDevice,
        recordingOutput: AVCaptureMovieFileOutput
    ) throws {
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw CameraCaptureError.unsupportedConfiguration
        }
        session.addInput(input)
        guard session.canAddOutput(photoOutput) else {
            session.removeInput(input)
            session.commitConfiguration()
            throw CameraCaptureError.unsupportedConfiguration
        }
        session.addOutput(photoOutput)
        guard session.canAddOutput(recordingOutput) else {
            session.removeOutput(photoOutput)
            session.removeInput(input)
            session.commitConfiguration()
            throw CameraCaptureError.unsupportedConfiguration
        }
        session.addOutput(recordingOutput)
        session.commitConfiguration()
        session.startRunning()
    }

    public func capturePhoto() async throws -> Data {
        guard session.isRunning else { throw CameraCaptureError.notRunning }
        guard photoContinuation == nil else { throw CameraCaptureError.captureInProgress }
        return try await withCheckedThrowingContinuation { continuation in
            photoContinuation = continuation
            photoOutput.capturePhoto(with: AVCapturePhotoSettings(), delegate: photoDelegate)
        }
    }

    func didCapture(_ photo: AVCapturePhoto?, _ error: Error?) {
        defer { photoContinuation = nil }
        if let error {
            photoContinuation?.resume(throwing: error)
        } else if let data = photo?.fileDataRepresentation() {
            photoContinuation?.resume(returning: data)
        } else {
            photoContinuation?.resume(throwing: CameraCaptureError.noData)
        }
    }
}

public enum CameraCaptureError: Error {
    case captureInProgress, unsupportedConfiguration
    case noDevice, notRunning
    case noData
}
