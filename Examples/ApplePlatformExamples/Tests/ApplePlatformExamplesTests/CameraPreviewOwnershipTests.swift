import AVFoundation
import AVPipeline
@testable import AVPipelineExample
import Foundation
import XCTest

final class CameraPreviewOwnershipTests: XCTestCase {
    @MainActor
    func testPlaybackEndClosesOnlyTheCurrentPreview() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let media = try CameraMedia(directory: directory)
        var machine = try CameraWorkflow.Machine.makeMachine(configuration: .init(attemptLimit: 2, mediaLimit: 2))
        let driver = CameraDriver(media: media) { try machine.send($0) }
        try machine.send(.start)
        try machine.send(.ready)

        let first = AVPlayer()
        try machine.send(.preview(item: 1))
        media.player = first
        driver.playbackEnded(first)
        XCTAssertEqual(machine.state.phase, .live)

        let replacement = AVPlayer()
        try machine.send(.preview(item: 2))
        media.player = replacement
        let before = machine.snapshot
        driver.playbackEnded(first)
        XCTAssertEqual(machine.snapshot, before)
        XCTAssertTrue(media.player === replacement)

        driver.playbackEnded(replacement)
        XCTAssertEqual(machine.state.phase, .live)
    }
}
