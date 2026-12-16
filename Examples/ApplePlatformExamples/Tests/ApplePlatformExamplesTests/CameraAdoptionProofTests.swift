import AVPipeline
import SwiftTLA
import SwiftTLACompiler
import XCTest

final class CameraAdoptionProofTests: XCTestCase {
    func testGeneratedMachineInitializesWithCompleteTypedState() throws {
        let machine = try CameraWorkflow.Machine.makeMachine(configuration: .init(attemptLimit: 8, mediaLimit: 2))
        let state: CameraWorkflow.State = machine.state

        XCTAssertEqual(state.phase, .starting)
    }

    func testTypedActionReplacesGeneratedState() throws {
        var machine = try CameraWorkflow.Machine.makeMachine(configuration: .init(attemptLimit: 8, mediaLimit: 2))
        let transitionBefore = machine.state
        try machine.send(.start)
        try machine.send(.ready)

        XCTAssertEqual(transitionBefore.phase, .starting)
        XCTAssertEqual(machine.state.phase, .live)
    }

    func testRejectedTypedActionPreservesGeneratedState() throws {
        let scenario = CameraChecks.cameraStart
        let observed = try scenario.checkPublicActions()
        XCTAssertEqual(observed.map(\.name), ["recordBeforeReady"])
        XCTAssertEqual(observed.map(\.verdict), [.passed])
    }

    func testCameraValidationCoversCaptureDecisionsAndReachesEachWorkflow() throws {
        let scenario = CameraChecks.cameraStart
        let report = try scenario.checkReport(maximumStates: 256)
        guard case .exhausted(let graph) = report.outcome else { return XCTFail(report.description) }
        XCTAssertEqual(report.checking.properties, [
            .busyCameraRejectsNewWork, .recordingOffersSaveAndDiscard, .stopAcceptsWriterResult,
            .discardAcceptsWriterResult, .cancellingDiscardsTheClip, .savingRequestsTheClip, .finishingReturnsToLive, .canTakePhoto, .canRecord, .canStop, .canDiscard, .canPreview
        ])
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/AVPipeline/CameraWorkflow.swift")
        let compiled = try CompiledModel(contentsOf: file, declarationNamed: "CameraWorkflow")
        XCTAssertEqual(scenario.configuration, .init(attemptLimit: 2, mediaLimit: 2))
        let rendered = try compiled.render(validation: scenario)
        let cfg = rendered.tlaBundle.cfg.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        for field in [\CameraWorkflow.Configuration.attemptLimit, \CameraWorkflow.Configuration.mediaLimit] {
            let identity = try XCTUnwrap(CameraWorkflow.Configuration.fieldIdentities[field])
            XCTAssertTrue(cfg.contains("CONSTANT \(identity.formalName) = 2"), rendered.tlaBundle.cfg)
        }
        XCTAssertEqual(rendered.checkNames, Set(report.checking.properties.compactMap { CameraWorkflow.Machine.formalPropertyNames[$0] }))
        XCTAssertEqual(graph.temporalResults[.finishingReturnsToLive]?.status, .satisfied)
        for goal: CameraWorkflow.Machine.Property in [.canTakePhoto, .canRecord, .canStop, .canDiscard, .canPreview] {
            guard case .reached(_, false) = report.goals[goal] else { return XCTFail(report.description) }
        }
        XCTAssertEqual(report.publicActions.map(\.verdict), [.passed])
    }

    func testGeneratedActorSerializesConcurrentDuplicateRecords() async throws {
        let actor = try CameraWorkflow.Machine.Actor(configuration: .init(attemptLimit: 8, mediaLimit: 2))
        try await actor.send(.start)
        try await actor.send(.ready)

        async let first = submitRecord(to: actor)
        async let second = submitRecord(to: actor)
        let submissions = await [first, second]
        let accepted = submissions.filter(\.isAccepted)
        let rejections = submissions.filter(\.isNoMatchingSuccessor)

        XCTAssertEqual(accepted.count, 1)
        XCTAssertEqual(rejections.count, 1)
        let finalState = await actor.state
        XCTAssertEqual(finalState.phase, .recording)
    }

    func testPendingPhotoKeepsTheCameraBusyUntilItsCallback() throws {
        var camera = try CameraWorkflow.Machine.makeMachine(configuration: .init(attemptLimit: 8, mediaLimit: 2))
        try camera.send(.start)
        XCTAssertEqual(try camera.describeEffects(arrivingAt: camera.snapshot), ["startCapture"])
        try camera.send(.startFailed)
        XCTAssertTrue(try camera.isEnabled(.start))
        try camera.send(.start)
        try camera.send(.ready)
        XCTAssertEqual(try camera.describeEffects(arrivingAt: camera.snapshot), [])
        try camera.send(.takePhoto)
        XCTAssertEqual(try camera.describeEffects(arrivingAt: camera.snapshot), ["capturePhoto"])
        XCTAssertFalse(try camera.isEnabled(.takePhoto))
        XCTAssertThrowsError(try camera.send(.record))
        try camera.send(.photoFinished)
        XCTAssertTrue(try camera.isEnabled(.takePhoto))
        XCTAssertTrue(try camera.isEnabled(.record))
    }

    func testZeroLimitsLeaveTheRecordingAndMediaDomainsEmpty() throws {
        var camera = try CameraWorkflow.Machine.makeMachine(configuration: .init(attemptLimit: 0, mediaLimit: 0))
        try camera.send(.start)
        try camera.send(.ready)

        XCTAssertEqual(camera.state.phase, .live)
        XCTAssertFalse(try camera.isEnabled(.record))
        XCTAssertFalse(try camera.isEnabled(.preview(item: 1)))
        XCTAssertFalse(try camera.isEnabled(.deleteItem(item: 1)))
        XCTAssertTrue(try camera.isEnabled(.takePhoto))
    }

    func testDeletingThePreviewedItemDismissesItBeforeRemovingItsFile() throws {
        var camera = try CameraWorkflow.Machine.makeMachine(configuration: .init(attemptLimit: 8, mediaLimit: 2))
        try camera.send(.start)
        try camera.send(.ready)
        try camera.send(.preview(item: 2))
        XCTAssertEqual(try camera.describeEffects(arrivingAt: camera.snapshot), ["showPreview(item: 2)"])
        try camera.send(.deleteItem(item: 1))
        XCTAssertEqual(camera.state.previewedItem, 2)
        XCTAssertEqual(try camera.describeEffects(arrivingAt: camera.snapshot), ["removeItem(item: 1)"])
        try camera.send(.deleteItem(item: 2))
        XCTAssertEqual(camera.state.phase, .live)
        XCTAssertEqual(try camera.describeEffects(arrivingAt: camera.snapshot), ["dismissPreview", "removeItem(item: 2)"])
    }

    func testTypedRecordingOutcomesReturnToLiveState() throws {
        for cancel in [false, true] {
            var machine = try CameraWorkflow.Machine.makeMachine(configuration: .init(attemptLimit: 8, mediaLimit: 2))
            try machine.send(.start)
            try machine.send(.ready)
            try machine.send(.record)
            XCTAssertEqual(try machine.describeEffects(arrivingAt: machine.snapshot), ["startWriter(attempt: 1)"])
            try machine.send(cancel ? .cancelRecording : .stopRecording)
            try machine.send(.writerFinished(attempt: 1))
            XCTAssertEqual(try machine.describeEffects(arrivingAt: machine.snapshot), cancel ? ["discardClip(attempt: 1)"] : ["keepClip(attempt: 1)"])
            XCTAssertEqual(machine.state.lastSavedAttempt, 0)
            let result = CameraWorkflow.Action.ClipResult(.succeeded, attempt: 1)
            try machine.send(cancel ? .discardCompleted(result: result) : .saveCompleted(result: result))
            XCTAssertEqual(machine.state.phase, .live)
            XCTAssertEqual(machine.state.lastSavedAttempt, cancel ? 0 : 1)
        }
    }

    @MainActor
    func testCancelDeliversAfterCommitAndLateWriterCannotFinishANewerRecording() async throws {
        final class Writer: CameraEffects {
            var stopped: [Int] = []
            var discarded: [Int] = []
            var kept: [Int] = []
            var phaseWhenStopped: CameraWorkflow.Phase?
            var phase: () -> CameraWorkflow.Phase? = { nil }
            func startCapture() {}
            func capturePhoto() {}
            func showPreview(item: Int) {}
            func dismissPreview() {}
            func removeItem(item: Int) {}
            func startWriter(attempt: Int) {}
            func stopWriter(attempt: Int) { stopped.append(attempt); phaseWhenStopped = phase() }
            func keepClip(attempt: Int) { kept.append(attempt) }
            func discardClip(attempt: Int) { discarded.append(attempt) }
        }
        let writer = Writer()
        var callback: (@Sendable (CameraWorkflow.Action) async throws -> Void)?
        let session = try CameraWorkflow.Machine.makeMachine(configuration: .init(attemptLimit: 8, mediaLimit: 2)).connect { send in
            callback = send
            return writer
        }
        writer.phase = { [weak session] in session?.machine.state.phase }
        let send = try XCTUnwrap(callback)
        try session.send(.start)
        try session.send(.ready)
        for id in 1...6 {
            try session.send(.record)
            try await send(.writerFinished(attempt: id))
            try await send(.saveCompleted(result: .init(.succeeded, attempt: id)))
        }
        try session.send(.record)
        XCTAssertTrue(try session.machine.isEnabled(.cancelRecording))
        XCTAssertTrue(writer.stopped.isEmpty)
        try session.send(.cancelRecording)
        XCTAssertEqual(writer.stopped, [7])
        XCTAssertEqual(writer.phaseWhenStopped, .cancelling)
        try await send(.writerFinished(attempt: 7))
        XCTAssertEqual(session.machine.state.phase, .discarding)
        XCTAssertEqual(session.machine.state.currentAttempt, 7)
        XCTAssertEqual(writer.discarded, [7])

        let discarding = session.machine.snapshot
        do {
            try await send(.writerFinished(attempt: 7))
            XCTFail("Accepted writer 7 a second time while discarding its clip")
        } catch GeneratedMachineError.noMatchingSuccessor {}
        XCTAssertEqual(session.machine.snapshot, discarding)
        XCTAssertEqual(writer.stopped, [7])
        XCTAssertEqual(writer.discarded, [7])
        XCTAssertEqual(writer.kept, Array(1...6))

        try await send(.discardCompleted(result: .init(.succeeded, attempt: 7)))
        try session.send(.record)
        let before = session.machine.snapshot
        do {
            try await send(.writerFinished(attempt: 7))
            XCTFail("Accepted writer 7 while recording 8")
        } catch GeneratedMachineError.noMatchingSuccessor {}
        XCTAssertEqual(session.machine.snapshot, before)
        XCTAssertEqual(session.machine.state.currentAttempt, 8)
        XCTAssertEqual(writer.discarded, [7])
    }

    func testGeneratedApplicationValuesAreSendable() throws {
        requireSendable(CameraWorkflow.State.self)
        requireSendable(CameraWorkflow.Action.self)
        requireSendable(CameraWorkflow.Machine.Actor.self)
    }

    private func submitRecord(to actor: CameraWorkflow.Machine.Actor) async -> ActorSubmission {
        do {
            try await actor.send(.record)
            return .accepted
        } catch let error as GeneratedMachineError {
            return .rejected(error)
        } catch {
            return .failed(String(describing: error))
        }
    }

    private func requireSendable<Value: Sendable>(_: Value.Type) {}

    private enum ActorSubmission: Sendable {
        case accepted
        case rejected(GeneratedMachineError)
        case failed(String)

        var isAccepted: Bool {
            if case .accepted = self { return true }
            return false
        }

        var isNoMatchingSuccessor: Bool {
            if case .rejected(.noMatchingSuccessor) = self { return true }
            return false
        }
    }
}
