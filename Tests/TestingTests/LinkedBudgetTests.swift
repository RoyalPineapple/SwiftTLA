@testable import CheckFixtures
import Foundation
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLATesting
import Testing

struct LinkedBudgetTests {
    @Test("An interrupted first row installs no partial reduction, and a limit that covers discovery and refinement is enough")
    func partialRow() throws {
        typealias Machine = _CheckedSubject<WideBudgetOwner>
        let starts = try Machine.initialMachines(configuration: .init(alternatives: 80, wrongReplyAt: -1))
        let root = try #require(starts.first)
        let nodes = try root.topology(starts.map(\.snapshot), selection: [], prefix: "")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ReductionStorage(root: directory)
        let plan = try LinkedSearch(nodes, limit: 70, storage: storage)
        #expect(plan.analyses == 1)
        #expect(plan.discoveryStates == 70)
        #expect(!plan.reduced)
        let role = try #require(plan.roles.first)
        #expect(role.fallback == "incomplete")
        #expect(role.reduction == nil)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(!files.contains { $0.hasSuffix(".reduction") || $0.hasSuffix(".partial") })

        let measured = try LinkedSearch(nodes)
        #expect(measured.discoveryStates == 81 && measured.refinementStates > 0)
        let covering = measured.discoveryStates + measured.refinementStates
        let retry = try LinkedSearch(nodes, limit: covering, storage: storage)
        let receipt = try #require(retry.roles.first?.reduction)
        #expect(!receipt.loaded && receipt.handle != nil)
        #expect(retry.discoveryStates == 81 && receipt.classes == 2)
        #expect(retry.refinementStates == measured.refinementStates)
        let restored = try LinkedSearch(nodes, limit: covering, storage: storage)
        #expect(restored.roles.first?.reduction?.loaded == true)
        #expect(restored.discoveryStates == 0)
    }

    @Test("An owner’s captured input retains its directed reply when independently rebound as a member")
    func capturedOwnerReply() throws {
        typealias Machine = _CheckedSubject<OrderedPosts>
        let request = CheckRequest<Machine>("OrderedPosts", checking: [], deadlock: nil)
        let starts = try Machine.initialMachines()
        let limit = defaultCheckStateLimit
        let preparation = LinkedCapture<Machine>.prepare(request, initial: starts, maximumStates: limit, plan: try LinkedSearch())
        guard case .capture(let observer) = preparation else {
            Issue.record("Expected an open graph for OrderedPosts: \(preparation)")
            return
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ReductionStorage(root: directory)
        let collect = CheckerRun.recordingSearch(observer, initial: starts, maximumStates: limit)
        var moves: [Machine.Action] = []
        _ = try collect(request.checking, false, false, [], true) { item in
            if case .edge(_, let action, _) = item.event { moves.append(action) }
        }
        #expect(moves.count == 9 && moves.filter { $0 == .post }.count == 2)
        let capture = try #require(try observer.publish(storage: storage))
        #expect(capture.operations == ["post"])
        // The reduction compares distinct labelled results. Both physical
        // post arms put the same messages in each FIFO and return true.
        #expect(capture.states == 7 && capture.edges == 8)

        // Rebinding checks both actual replies against the stored output batch.
        let route = SystemLink(role: "owner", producers: [], receives: true, handler: nil,
                               dropped: [], capacity: 1, returns: true, operations: ["post"])
        let node = LinkedNode(path: "owner", index: 0, starts: starts.map { SystemMemberState($0) },
                              route: route, copies: false, bounds: [:], selection: [], children: [], reason: nil) { state, _, query in
            let machine = try state.machine(as: Machine.self)
            return LinkedObservation(refused: [], failed: [], reached: [], idle: try machine.isIdle(reading: query),
                                     unfinished: try machine._hasUnfinishedProcess, queues: machine.snapshot.queues.map(\.pending))
        }
        let rebind = try LinkedSearch([node], limit: limit, storage: storage)
        let result = try #require(rebind.roles.first?.reduction)
        #expect(result.loaded && result.handle == capture.handle && result.behavior == capture.behavior)
        #expect(rebind.discoveryStates == 0)
    }

    @Test("The linked plan identifies concrete redirects with or without parent recording")
    func captureDoesNotDetermineRedirects() throws {
        typealias Machine = _CheckedSubject<WideBudgetOwner>
        let starts = try Machine.initialMachines(configuration: .init(alternatives: 3, wrongReplyAt: -1))
        let selection = try ClaimSelection<Machine>(model: "WideBudgetOwner", selection: [])
        let request = CheckRequest<Machine>("WideBudgetOwner", checking: selection.checked, deadlock: nil, starts: { _ in starts })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let limit = defaultCheckStateLimit
        let plan = try request.linkedSearch(initial: starts, maximumStates: limit, storage: ReductionStorage(root: directory))
        try #require(plan.reduced)
        let preparation = LinkedCapture<Machine>.prepare(request, initial: starts, maximumStates: limit, plan: plan)
        guard case .capture(let observer) = preparation else {
            Issue.record("Recording must be available for the configured owner: \(preparation)")
            return
        }
        var rows: [[Machine.Action]] = []
        var redirected: [Set<Int>] = []
        for recorder in [nil, observer] {
            var actions: [Machine.Action] = []
            let search = CheckerRun.linkedSearch(plan, initial: starts, maximumStates: limit, capture: recorder)
            let result = try search(request.checking, false, false, [], true) { item in
                if case .edge(_, let action, _) = item.event { actions.append(action) }
            }
            let identity = try #require(result.summary.identityEvidence)
            // All three asks return true. Only the first concrete choice is
            // the stored representative of that service class.
            #expect(identity.redirectedEdges.count == 2)
            if let recorder {
                let receipt = try #require(try recorder.publish(storage: ReductionStorage(root: directory)))
                #expect(receipt.states == result.summary.states)
                #expect(receipt.operations == [])
            }
            rows.append(actions)
            redirected.append(identity.redirectedEdges)
        }
        #expect(rows[0] == rows[1])
        #expect(redirected[0] == redirected[1])
    }

    private func prepared<Spec: SystemSpecification>(
        _: SystemSnapshot<Spec>.Type, name: String, starts: [SystemSnapshot<Spec>],
        expectedStates: Int, expectedEdges: Int, expectedClasses: Int, reply: TLAValue
    ) throws {
        typealias Machine = SystemSnapshot<Spec>
        let root = try #require(starts.first)
        let selection = try ClaimSelection<Machine>(model: name, selection: [])
        let request = CheckRequest<Machine>(name, checking: selection.checked, deadlock: nil, starts: { _ in starts })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = ReductionStorage(root: directory)
        let cold = try request.linkedSearch(initial: starts, maximumStates: 1_000_000, storage: storage)
        try #require(cold.roles.count == 1)
        let role = cold.roles[0]
        #expect(role.name == "service")
        #expect(role.states == expectedStates && role.edges == expectedEdges && role.classes == expectedClasses)
        #expect(role.fallback == nil)
        #expect(cold.analyses == 1 && cold.discoveryStates == expectedStates)
        let built = try #require(role.reduction)
        let handle = try #require(built.handle)
        #expect(built.built && built.partitioned && !built.loaded && built.bytes > 0)

        let warm = try request.linkedSearch(initial: starts, maximumStates: 1_000_000, storage: storage)
        try #require(warm.roles.count == 1)
        #expect(warm.analyses == 0 && warm.discoveryStates == 0)
        #expect(warm.roles[0].states == expectedStates && warm.roles[0].edges == expectedEdges && warm.roles[0].classes == expectedClasses)
        let cached = try #require(warm.roles[0].reduction)
        #expect(cached.handle == handle && cached.behavior == built.behavior)
        #expect(cached.loaded && !cached.built && !cached.partitioned)

        let concrete = try request.checkReport(initial: starts, maximumStates: 1_000)
        let reduced = try request.checkReport(initial: starts, maximumStates: 1_000, plan: cold)
        let reused = try request.checkReport(initial: starts, maximumStates: 1_000, plan: warm)
        guard case .exhausted(let full) = concrete.outcome,
              case .exhausted(let projected) = reduced.outcome,
              case .exhausted(let loaded) = reused.outcome else {
            Issue.record("All three searches of \(name) must exhaust")
            return
        }
        let projectedFull = try Set(full.states.map(cold.key))
        let projectedCold = try Set(projected.states.map(cold.key))
        let projectedWarm = try Set(loaded.states.map(warm.key))
        #expect(projectedCold == projectedFull && projectedWarm == projectedCold)

        let reports = try [concrete, reduced, reused].map {
            try SwiftTLATesting.CheckReport(model: name, search: $0, describedBy: root, claims: selection)
        }
        let reference = try #require(reports.first)
        let goal = try #require(selection.checked.first { ClaimSelection<Machine>.name($0) == "completed" })
        for report in reports {
            #expect(report.outcome == .held)
            #expect(report.claims == reference.claims)
            #expect(report.claims["completed"] == .reached)
            let witness = try #require(report.witnesses["completed"])
            let turns = witness.steps.compactMap(\.turn)
            try #require(turns.count == witness.steps.count)
            let replies = turns.flatMap(\.events.delivered).filter { $0.sender == "service" }
            #expect(replies.count == 1)
            #expect(replies.map(\.receiver) == ["client"])
            #expect(replies.map(\.arguments) == [[reply]])
            try request.verifyLinkedWitness(initial: starts, property: goal, turns: turns)
        }
        #expect(reports[1].witnesses == reports[2].witnesses)
    }

    @Test("The ordinary preparation and warm restoration cover 63, 64, 65 and 81 actual service states",
          arguments: [62, 63, 64, 80])
    func widePreparation(alternatives: Int) throws {
        typealias Machine = _CheckedSubject<WideBudgetOwner>
        let starts = try Machine.initialMachines(configuration: .init(alternatives: alternatives, wrongReplyAt: -1))
        try prepared(Machine.self, name: "WideBudgetOwner", starts: starts,
                     expectedStates: alternatives + 1, expectedEdges: alternatives, expectedClasses: 2, reply: .bool(true))
    }

    @Test("The two-state dense typed domain has 1,200 edges even though its cutoff used to count only 1,024 units of work")
    func densePreparation() throws {
        typealias Machine = _CheckedSubject<DenseBudgetOwner>
        let starts = try Machine.initialMachines()
        try prepared(Machine.self, name: "DenseBudgetOwner", starts: starts,
                     expectedStates: 2, expectedEdges: 1_200, expectedClasses: 1, reply: .int(0))
    }

    @Test("Standalone capture publishes the actual states across the former arbitrary state cutoff",
          arguments: [62, 63, 64, 80])
    func standaloneWide(alternatives: Int) async throws {
        let report = try await Self.wideStandaloneReport(alternatives: alternatives)
        #expect(report.outcome == .held)
        #expect(report.claims["validChoice"] == .held)
        #expect(report.distinctStates == alternatives + 1)
        let receipt = try #require(report.reduction)
        #expect(receipt.handle != nil)
        #expect(receipt.states == alternatives + 1 && receipt.edges == alternatives && receipt.classes == 2)
        #expect(receipt.operations == ["ask"])
    }

    private static func wideStandaloneReport(alternatives: Int) async throws -> SwiftTLATesting.CheckReport {
        switch alternatives {
        case 62: return try await #check(WideBudgetService.self, configuration: .init(alternatives: 62, wrongReplyAt: -1))
        case 63: return try await #check(WideBudgetService.self, configuration: .init(alternatives: 63, wrongReplyAt: -1))
        case 64: return try await #check(WideBudgetService.self, configuration: .init(alternatives: 64, wrongReplyAt: -1))
        default: return try await #check(WideBudgetService.self, configuration: .init(alternatives: 80, wrongReplyAt: -1))
        }
    }

    @Test("The dense ordinary standalone capture is reusable by an actual parent check")
    func standaloneDense() async throws {
        let standalone = try await #check(DenseBudgetService.self)
        #expect(standalone.outcome == .held)
        #expect(standalone.distinctStates == 2)
        let receipt = try #require(standalone.reduction)
        #expect(receipt.handle != nil)
        #expect(receipt.states == 2 && receipt.edges == 1_200 && receipt.classes == 1)
        #expect(receipt.operations == ["inspect"])

        let parent = try await #check(DenseBudgetOwner.self)
        #expect(parent.claims["evenAnswer"] == .held)
        #expect(parent.claims["completed"] == .reached)
        #expect(parent.replayedLinkedWitnesses == true)
        let role = try #require(parent.linkedRoles?.first)
        #expect(role.states == 2 && role.edges == 1_200 && role.classes == 1)
        let cached = try #require(role.reduction)
        #expect(cached.handle == receipt.handle && cached.loaded && !cached.built && !cached.partitioned)
        let witness = try #require(parent.witnesses["completed"])
        let turns = witness.steps.compactMap(\.turn)
        let replies = turns.flatMap(\.events.delivered).filter { $0.sender == "service" }
        #expect(replies.map(\.arguments) == [[.int(0)]])
        typealias Machine = _CheckedSubject<DenseBudgetOwner>
        let start = try Machine(configuredWith: .init())
        let property = try #require(Machine.Property.allCases.first { Machine.formalPropertyNames[$0] == "completed" })
        try type(of: start).verify(initial: [start], property: property, turns: turns)
    }

    private static func plantedReplyReport() async throws -> SwiftTLATesting.CheckReport {
        // The system's specification is named: in this target Swift does not always infer it from the model, and
        // which other files the target holds changes whether it does (it stopped when #584's fixtures arrived).
        try await #check<WideBudgetOwner, WideBudgetOwner._SwiftTLASystem>(WideBudgetOwner.self,
                         configuration: WideBudgetOwner.Configuration(alternatives: 80, wrongReplyAt: 80),
                         claims: \WideBudgetOwner.successfulIfFinished, failing: \WideBudgetOwner.successfulIfFinished)
    }

    @Test("A late reply-only bug remains observable after the service's wide private state is reduced")
    func plantedReplyBug() async throws {
        let report = try await Self.plantedReplyReport()
        #expect(report.claims["successfulIfFinished"] == .violated)
        let scope = try #require(report.linkedRoles?.first)
        #expect(scope.states == 81 && scope.edges == 80 && scope.classes == 2)
        #expect(scope.fallback == nil)
        let witness = try #require(report.trace)
        let turns = witness.steps.compactMap(\.turn)
        let replies = turns.flatMap(\.events.delivered).filter { $0.sender == "service" }
        #expect(replies.map(\.receiver) == ["client"])
        #expect(replies.map(\.arguments) == [[.bool(false)]])
        typealias Machine = _CheckedSubject<WideBudgetOwner>
        let machine = try Machine(configuredWith: .init(alternatives: 80, wrongReplyAt: 80))
        let property = try #require(Machine.Property.allCases.first {
            Machine.formalPropertyNames[$0] == "successfulIfFinished"
        })
        try type(of: machine).verify(initial: [machine], property: property, turns: turns)
    }

    @Test("An explicitly limited check remains concrete and a capped leaf does not publish an exhausted reduction")
    func explicitLimits() async throws {
        let concrete = try await #check(WideBudgetOwner.self, configuration: .init(alternatives: 64, wrongReplyAt: -1),
                                         maximumStates: 500)
        #expect(concrete.outcome == .held)
        #expect(concrete.claims["completed"] == .reached)
        #expect(concrete.distinctStates != nil)
        #expect(concrete.exploredKeys == nil)
        #expect(concrete.linkedRoles?.first?.fallback == "concrete state limit")

        var capped: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            capped = try await #check(WideBudgetService.self, configuration: .init(alternatives: 64, wrongReplyAt: -1), maximumStates: 2)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains("WideBudgetService did not finish: the search reached its limit of 2 states") }
        }
        let incomplete = try #require(capped)
        #expect(incomplete.outcome == .stateLimitReached)
        #expect(incomplete.reduction == nil)
    }

    @Test("A cancelled discovery of a wide leaf cannot publish cached evidence")
    func cancelledWideDiscovery() async throws {
        typealias Machine = _CheckedSubject<WideBudgetOwner>
        let starts = try Machine.initialMachines(configuration: .init(alternatives: 80, wrongReplyAt: -1))
        let request = CheckRequest<Machine>("WideBudgetOwner", checking: Set(Machine.Property.allCases), deadlock: nil, starts: { _ in starts })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let entered = DispatchSemaphore(value: 0)
        let task = Task.detached {
            try request.linkedSearch(initial: starts, maximumStates: 1_000_000,
                storage: ReductionStorage(root: directory), workers: 2, observe: { event in
                    guard case .discovery("service", true) = event else { return }
                    entered.signal()
                    let deadline = Date().addingTimeInterval(5)
                    while !LaneCancellation.isCancelled, Date() < deadline { Thread.sleep(forTimeInterval: 0.001) }
                })
        }
        Thread.detachNewThread {
            _ = entered.wait(timeout: .now() + 4)
            task.cancel()
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        #expect(!files.contains { $0.hasSuffix(".reduction") || $0.hasSuffix(".partial") })
    }
}
