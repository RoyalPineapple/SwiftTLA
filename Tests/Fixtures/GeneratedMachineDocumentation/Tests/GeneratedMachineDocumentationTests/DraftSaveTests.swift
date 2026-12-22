import GeneratedMachineDocumentation
#if compiler(>=6.2)
@_spi(NativeCheckConcurrency) import SwiftTLA
#else
import SwiftTLA
#endif
import Testing

struct DraftSaveTests {
    #if compiler(>=6.2)
    @MainActor
    @Test("The app check preserves both walkthrough results and propagates errors and cancellation")
    func concurrentWalkthroughUsesTheSameCheck() async throws {
        for repaired in [false, true] {
            let synchronous = try DraftSaveWalkthrough.run(repaired: repaired)
            let concurrent = try await DraftSaveWalkthrough.runAsync(repaired: repaired)
            #expect(concurrent == synchronous)
        }

        let start = try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: true))
        await #expect(throws: ExplorationError.invalidStateLimit(0)) {
            try await start.checkReportAsync(properties: [.truthfulBadge], checkDeadlock: false, maximumStates: 0)
        }

        let cancelled = Task { try await DraftSaveWalkthrough.runAsync(repaired: false) }
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
    }
    #endif

    @MainActor
    @Test("The app surface connects typed starts, actions, effects, and selected checks")
    func publicDraftSaveSurface() async throws {
        let configuration = DraftSave.Configuration(acknowledgeEveryEdit: false)
        let start = try DraftSave.Machine.makeMachine(configuration: configuration)
        let state: DraftSave.State = start.state
        let restored = try DraftSave.Machine.makeMachine(state, configuration: configuration)
        #expect(restored.snapshot == start.snapshot)

        let edit: DraftSave.Action = .edit
        let acknowledge: DraftSave.Action = .acknowledged(request: 1)
        var requests: [DraftSave.Output] = []
        let session = restored.connect { request, _ in requests.append(request) }
        defer { session.close() }
        try session.send(edit)
        try session.send(.save)
        #expect(requests == [.write(request: 1, revision: 1)])
        try session.send(acknowledge)
        #expect(session.machine.state.looksSaved)

        let invariant: DraftSave.Machine.Property = .truthfulBadge
        let report = try start.checkReport(properties: [invariant], checkDeadlock: false, maximumStates: 2_048)
        #expect(report.coverage.propertyResults[invariant]?.observed == .satisfied)

        let actor = try await DraftSave.Machine.Actor(state, configuration: configuration) { _, _, _ in }
        try await actor.send(edit)
        let actorState = await actor.state
        #expect(actorState.revision == 1)
    }

    @Test("Equal public starts can have different configured transitions")
    func configurationChangesBehaviorWithTheSameStartingState() throws {
        var broken = try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: true))
        var repaired = try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: false))
        try #require(broken.state == repaired.state)

        for action in [DraftSave.Action.edit, .save, .edit, .acknowledged(request: 1)] {
            try broken.send(action)
            try repaired.send(action)
        }
        #expect(broken.state.revision == repaired.state.revision)
        #expect(broken.state.savedRevision == repaired.state.savedRevision)
        #expect(broken.state.looksSaved)
        #expect(!repaired.state.looksSaved)
    }

    @Test("The installed walkthrough reports the same action order and scope before and after repair")
    func sharedWalkthroughFindsAndRepairsTheDefect() throws {
        let broken = try DraftSaveWalkthrough.run(repaired: false).split(separator: "\n")
        let repaired = try DraftSaveWalkthrough.run(repaired: true).split(separator: "\n")
        try #require(broken.count == 3 && repaired.count == 3)

        let actions = "edit → save → edit → acknowledged(request: 1)"
        #expect(broken[1] == actions)
        #expect(repaired[1] == actions)
        for summary in [broken[0], repaired[0]] {
            #expect(summary.contains("full snapshot identity"))
            #expect(summary.contains("1 starting candidate (current snapshot)"))
            #expect(summary.contains("2048-state limit"))
        }
        #expect(broken[0].hasPrefix("Property violated"))
        #expect(broken[0].contains("stopped on counterexample"))
        #expect(broken[2] == "Public replay reached revision 2 with saved revision 1.")
        #expect(repaired[0].hasPrefix("Selected checks held"))
        #expect(repaired[0].contains("search exhausted"))
        #expect(repaired[2] == "The old acknowledgment leaves the newer edit unsaved.")
    }

    @Test("The checker finds an acknowledgment arriving after the next edit, and public send replays it")
    func discoversAndReplaysAStaleAcknowledgment() throws {
        let start = try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: true))
        let report = try start.checkReport(properties: [.truthfulBadge], checkDeadlock: false, maximumStates: 2_048)
        guard case .counterexample(let witness) = report.outcome else {
            Issue.record("Expected an acknowledgment to hide an unsaved edit: \(report)")
            return
        }
        #expect(report.coverage.stopReason == .counterexample)
        #expect(report.coverage.searchIdentity == .fullSnapshot)
        #expect(report.coverage.propertyResults[.truthfulBadge]?.observed == .violated)
        let debugSummary = String(reflecting: witness)
        #expect(debugSummary.hasPrefix("Safety counterexample (transitions=4, snapshots=5, violations=1, arrival="))
        let transitions = witness.transitions
        #expect(transitions.map(\.action) == [.edit, .save, .edit, .acknowledged(request: 1)])
        #expect(witness.invariantLocation(for: .truthfulBadge) != nil)
        let replay = try witness.replay(from: start)
        let publicReplay = try #require(replay.publicSendEvidence)
        #expect(publicReplay.stepCount == 4)
        #expect(publicReplay.machine.snapshot == transitions.last?.after)
        #expect(publicReplay.machine.state.revision == 2)
        #expect(publicReplay.machine.state.savedRevision == 1)
        #expect(publicReplay.machine.state.looksSaved)
    }

    @Test("The repaired check exhausts the same scope and the stale acknowledgment leaves the badge dirty")
    func repairedBadgeIsTruthfulWithinTheFiniteModel() throws {
        let start = try DraftSave.Machine.makeMachine(configuration: .init(acknowledgeEveryEdit: false))
        let report = try start.checkReport(properties: [.truthfulBadge], checkDeadlock: false, maximumStates: 2_048, stateComparison: .exact)
        requireDraftSaveInvariants(report, scope: .init(start: start, invariants: [.truthfulBadge], maximumStates: 2_048))

        var editor = start
        for action in [DraftSave.Action.edit, .save, .edit, .acknowledged(request: 1)] {
            try editor.send(action)
        }
        #expect(editor.state.savedRevision == 1)
        #expect(editor.state.revision == 2)
        #expect(!editor.state.looksSaved)

        let capped = try start.checkReport(properties: [.truthfulBadge], checkDeadlock: false, maximumStates: 1)
        #expect(capped.coverage.stopReason != .exhausted)
        #expect(capped.coverage.propertyResults[.truthfulBadge]?.observed != .satisfied)
    }
}
