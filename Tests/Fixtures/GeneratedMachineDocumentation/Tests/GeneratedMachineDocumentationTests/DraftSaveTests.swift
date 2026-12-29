import GeneratedMachineDocumentation
#if compiler(>=6.2)
@_spi(Checking) @_spi(NativeCheckConcurrency) import SwiftTLA
#else
@_spi(Checking) import SwiftTLA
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

        let start = try DraftSave.makeMachine(configuration: .init(acknowledgeEveryEdit: true))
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
        let start = try DraftSave.makeMachine(configuration: configuration)
        let state: DraftSave = start
        let restored = try DraftSave.makeMachine(state, configuration: configuration)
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
        #expect(session.machine.looksSaved)

        let invariant: DraftSave.Property = .truthfulBadge
        let report = try start.checkReport(properties: [invariant], checkDeadlock: false, maximumStates: 2_048)
        #expect(report.coverage.propertyResults[invariant]?.observed == .satisfied)

        let actor = try await DraftSave.Actor(state, configuration: configuration) { _, _, _ in }
        try await actor.send(edit)
        let actorState = await actor.state
        #expect(actorState.revision == 1)
    }

    @Test("Equal public starts can have different configured transitions")
    func configurationChangesBehaviorWithTheSameStartingState() throws {
        var broken = try DraftSave.makeMachine(configuration: .init(acknowledgeEveryEdit: true))
        var repaired = try DraftSave.makeMachine(configuration: .init(acknowledgeEveryEdit: false))
        try #require(broken.acknowledgeEveryEdit != repaired.acknowledgeEveryEdit)
        try #require(broken.looksSaved == repaired.looksSaved)
        for key in [\DraftSave.revision, \.savedRevision, \.nextRequest, \.firstRequest,
                    \.firstRevision, \.secondRequest, \.secondRevision] {
            try #require(broken[keyPath: key] == repaired[keyPath: key])
        }

        for action in [DraftSave.Action.edit, .save, .edit, .acknowledged(request: 1)] {
            try broken.send(action)
            try repaired.send(action)
        }
        #expect(broken.revision == repaired.revision)
        #expect(broken.savedRevision == repaired.savedRevision)
        #expect(broken.looksSaved)
        #expect(!repaired.looksSaved)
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
        #expect(broken[2] == "The trace ends at revision 2 with saved revision 1.")
        #expect(repaired[0].hasPrefix("Selected checks held"))
        #expect(repaired[0].contains("search exhausted"))
        #expect(repaired[2] == "The old acknowledgment leaves the newer edit unsaved.")
    }

    @Test("The checker finds an acknowledgment arriving after the next edit")
    func discoversAStaleAcknowledgment() throws {
        let start = try DraftSave.makeMachine(configuration: .init(acknowledgeEveryEdit: true))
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
        let arrival = try #require(transitions.last?.after)
        #expect(arrival.revision == 2)
        #expect(arrival.savedRevision == 1)
        #expect(arrival.looksSaved)
    }

    @Test("The repaired check exhausts the same scope and the stale acknowledgment leaves the badge dirty")
    func repairedBadgeIsTruthfulWithinTheFiniteModel() throws {
        let start = try DraftSave.makeMachine(configuration: .init(acknowledgeEveryEdit: false))
        let report = try start.checkReport(properties: [.truthfulBadge], checkDeadlock: false, maximumStates: 2_048, stateComparison: .exact)
        requireDraftSaveInvariants(report, scope: .init(start: start, invariants: [.truthfulBadge], maximumStates: 2_048))

        var editor = start
        for action in [DraftSave.Action.edit, .save, .edit, .acknowledged(request: 1)] {
            try editor.send(action)
        }
        #expect(editor.savedRevision == 1)
        #expect(editor.revision == 2)
        #expect(!editor.looksSaved)

        let capped = try start.checkReport(properties: [.truthfulBadge], checkDeadlock: false, maximumStates: 1)
        #expect(capped.coverage.stopReason != .exhausted)
        #expect(capped.coverage.propertyResults[.truthfulBadge]?.observed != .satisfied)
    }
}
