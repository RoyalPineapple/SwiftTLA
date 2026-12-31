@testable import CheckFixtures
import Foundation
@testable import SwiftTLA
@testable import SwiftTLATesting
import Testing

struct RecoveryPathTests {
    @Test("An interrupted breadcrumb cannot splice two phases, sources or searches")
    func interruptedPublication() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let site = CheckSite(directory: directory)
        defer { site.remove() }
        let file = directory.appendingPathComponent(CheckSite.file)
        let child = try #require(ChildSite<CyclingCounter>(site: site))
        _ = try #require(child.beginSearch(retaining: true))
        child.site("action east")
        child.source(1)
        let old = try Data(contentsOf: file)
        let snapshot = try #require(site.read())
        let second = try #require(child.beginSearch(retaining: true))
        child.site("action west")
        child.source(4)
        let new = try Data(contentsOf: file)
        #expect(site.read()?.storage == second)
        #expect(site.read()?.source == 4)

        // Publish the opening generation and an arbitrary prefix, leaving the old tail.
        // Also simulate a reordered write where the new markers surround one stale field.
        var interrupted = new
        interrupted.replaceSubrange((CheckSite.size - 8)..., with: old.suffix(8))
        try interrupted.write(to: file)
        #expect(site.read() == nil)
        for offset in [0, 8, 16, 24, 32, CheckSite.size - 16, CheckSite.size - 8] {
            var damaged = new
            damaged[offset] ^= 1
            try damaged.write(to: file)
            #expect(site.read() == nil, "Accepted changed byte at \(offset)")
        }
        try new.prefix(64).write(to: file)
        #expect(site.read() == nil)

        // The one parent snapshot stays bound to its old source even if the slot disappears.
        let log = TraceLog("")
        let crash = log.report(model: "Example", maximumStates: 10, signal: "SIGILL",
                               failure: RuntimeFailure(), location: snapshot)
        guard case .crashed(let retained) = crash.outcome else {
            Issue.record("Expected original signal")
            return
        }
        #expect(retained.during == "action east (source 2, incomplete path)")
        #expect(snapshot.storage == directory)
        let missing = log.report(model: "Example", maximumStates: 10, signal: "SIGILL",
                                 failure: RuntimeFailure(), location: site.read())
        guard case .crashed(let original) = missing.outcome else {
            Issue.record("Expected original signal")
            return
        }
        #expect(original.signal == "SIGILL")
        #expect(original.during == "unknown phase (incomplete evidence)")
        #expect(missing.trace == nil)
    }

    @Test("An oversized phase invalidates a previous complete receipt and can be superseded")
    func oversizedSite() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let site = CheckSite(directory: directory)
        defer { site.remove() }
        let child = try #require(ChildSite<CyclingCounter>(site: site))
        child.site("before")
        #expect(site.read()?.phase == "before")
        child.site(String(repeating: "é", count: CheckSite.size))
        #expect(site.read() == nil)
        child.site("after")
        #expect(site.read()?.phase == "after")
    }

    @Test("The current source binds to exactly one retained search, including delayed claim reads")
    func receiptOwnership() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let site = CheckSite(directory: directory)
        defer { site.remove() }
        typealias Counter = CyclingCounter
        let child = try #require(ChildSite<Counter>(site: site))
        func publish(_ folder: URL, occurrence: Int) throws -> SharedDiscovery.Frozen {
            guard var writer = SharedDiscovery(writing: folder, capacity: 2) else {
                throw ExplorationError.configurationMismatch
            }
            try writer.append(id: 0, source: nil, slot: 0, occurrence: occurrence, receipt: nil)
            try writer.append(id: 1, source: 0, slot: occurrence, occurrence: occurrence, receipt: nil)
            return try writer.finish()
        }

        let first = try publish(try #require(child.beginSearch(retaining: true)), occurrence: 3)
        child.source(1)
        #expect(site.read()?.storage == directory)
        let secondFolder = try #require(child.beginSearch(retaining: true))
        #expect(site.read()?.source == nil)
        #expect(secondFolder != directory)
        // The new mapping does not exist until the admission writer opens it.
        child.action(Counter.Action.advance, at: 1)
        let beforeOpening = try #require(site.read())
        #expect(beforeOpening.storage == secondFolder)
        if let _ = SharedDiscovery(reading: secondFolder) { Issue.record("Reused the first search") }
        let second = try publish(secondFolder, occurrence: 9)
        child.action(Counter.Action.advance, at: 1)
        let claim = try #require(Counter.invariantProperties.first)
        child.temporal(claim, at: nil)
        #expect(site.read()?.source == nil)
        child.source(1)
        let location = try #require(site.read())
        #expect(location.source == 1)
        #expect(location.phase.hasPrefix("temporal claim "))
        let selected = try #require(location.storage)
        guard let recovered = SharedDiscovery(reading: selected) else {
            Issue.record("The second search left no readable evidence")
            return
        }
        #expect(recovered.entry(1)?.slot == 9)
        #expect(first.entry(1)?.slot == 3)
        #expect(second.entry(1)?.slot == 9)

        // A failed setup and a later streaming search must preserve the phase only.
        let occupied = site.storage(3)
        try FileManager.default.createDirectory(at: occupied, withIntermediateDirectories: false)
        #expect(child.beginSearch(retaining: true) == nil)
        child.source(1)
        #expect(site.read()?.storage == nil)
        #expect(child.beginSearch(retaining: false) == nil)
        child.source(1)
        #expect(site.read()?.storage == nil)
    }

    @Test("A crash recovers the second start and the admitted nested choice, ending before the overflow")
    func selectedStartAndChoice() async throws {
        let starts = try RecoveryPath.initialMachines()
        try #require(starts.map { $0.origin } == [7, 13, 19])

        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(RecoveryPath.self, maximumStates: 10)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("RecoveryPath crashed in action overflow") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("Expected an overflow, got \(String(describing: report?.outcome))")
            return
        }
        #expect(crash.during == "action overflow")
        let path = try #require(report?.trace)
        let second = String(starts[1].origin)
        #expect(path.steps.map { $0.state["origin"] } == [second, second, second])
        try #require(path.steps.map(\.action) == [nil, "choose", "prepare"])
        let choice = try #require(path.steps[1].choice)
        #expect(choice.taken == [2, 1])
        #expect(choice.values == [.int(2), .int(1)])
        #expect(path.steps.map { $0.state["count"] } == [Int.max - 3, Int.max - 1, Int.max].map(String.init))
        #expect(path.cycleStart == nil)
    }

    @Test("Recovery selects the committed owner and receiver, then replays both physical calls through the same endpoint")
    func selectedLinkedPrefix() async throws {
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(RecoveryAliases.self, maximumStates: 80)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("RecoveryAliases crashed in action overflow") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("Expected an overflow after both calls")
            return
        }
        #expect(crash.during == "action overflow")
        #expect(crash.signal == "SIGTRAP" || crash.signal == "SIGILL")
        let path = try #require(report?.trace)
        try #require(path.steps.count == 8)
        let turns = try path.steps.map { try #require($0.turn) }
        #expect(turns[0].call == nil)
        #expect(turns.dropFirst().allSatisfy { $0.call != nil && $0.choice != nil })
        #expect(turns.map { $0.events.pending.count } == [0, 1, 1, 0, 1, 1, 0, 0])
        let delivered = turns.flatMap(\.events.delivered)
        #expect(delivered == turns.flatMap(\.events.queued))
        #expect(delivered.map(\.sender) == ["reader", "pair", "reader", "pair"])
        #expect(delivered.map(\.receiver) == ["pair", "reader", "pair", "reader"])
        #expect(delivered.map(\.arguments) == [[], [.int(2)], [], [.int(2)]])
        let addresses = delivered.compactMap(\.address)
        #expect(addresses.map(\.service) == ["primary", "primary", "secondary", "secondary"])
        #expect(addresses.map(\.site) == [0, 0, 1, 1])
        for step in path.steps {
            #expect(step.state["self.target"] == "2")
            #expect(step.state["pair.high"] == "1")
            #expect(step.state["pair.low"] == "0")
        }
        // The reader commits each answer on its next process turn, after delivery.
        #expect(path.steps.map { $0.state["reader.self.first"] } == ["0", "0", "0", "0", "2", "2", "2", "2"])
        #expect(path.steps.map { $0.state["reader.self.second"] } == ["0", "0", "0", "0", "0", "0", "0", "2"])
        #expect(path.steps.last?.state["reader.self.finished"] == "true")
    }

    @Test("Recovery selects the sparse caller, its directed request and reply, and stops before the overflow")
    func selectedCopyPrefix() async throws {
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(RecoveryCopies.self, copies: [\.$clients: 2], maximumStates: 80)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("RecoveryCopies crashed in action overflow") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("Expected an overflow after the sparse client was served")
            return
        }
        #expect(crash.during == "action overflow")
        #expect(crash.signal == "SIGTRAP" || crash.signal == "SIGILL")
        let path = try #require(report?.trace)
        let turns = try path.steps.map { try #require($0.turn) }
        let calls = try turns.dropFirst().map { try #require($0.call) }
        let first = MemberID<TicketClient>(number: 1).tlaValue
        let second = MemberID<TicketClient>(number: 2).tlaValue
        #expect(calls.prefix(2).map(\.name) == ["reserve", "open"])
        #expect(calls.prefix(2).map(\.arguments) == [[first], [second]])
        try #require(calls.count > 2)
        #expect(calls[2].arguments == [second])
        let delivered = turns.flatMap(\.events.delivered)
        #expect(delivered == turns.flatMap(\.events.queued))
        let directed = delivered.compactMap(\.address)
        #expect(directed.map(\.operation) == ["issue", "issue"])
        #expect(directed.compactMap(\.copy) == [2, 2])
        #expect(turns.last?.events.pending.isEmpty == true)
        #expect(path.steps.last?.state["self.served"] == "true")
        #expect(path.steps.last?.state["self.count"] == "100000")
    }

    @Test("Copy recovery requires the pool, a legal creation ID and an actual current caller")
    func copyEvidence() throws {
        typealias Machine = _CheckedSubject<TicketHall>
        let bounds = ["clients": 2]
        let machine = try #require(try Machine.initialMachines(copies: bounds).first)
        let saved = try machine.formalProjection(of: machine.snapshot)
        #expect(throws: ModelCompositionError.copiesUnbounded("clients")) {
            try Machine._recordedInitial(saved, copies: [:])
        }
        let root = try #require(try Machine._recordedInitial(saved, copies: bounds))
        #expect(root.snapshot == machine.snapshot)
        #expect(root.copyBounds == bounds)
        for number in [0, 3] {
            let call = try machine.formalCall(for: .open(id: .init(number: number)))
            #expect(throws: DiscoveryError.invalidRecordedMember(index: 0)) { try root._recordedAction(call) }
        }
        var active = root
        try active.step(.open(id: .init(number: 2)))
        let turns = try (1...active.layout.count).flatMap { try active.insideStep($0) }
        try #require(turns.count == 1)
        let step = turns[0]
        let call = try active.formalCall(for: step.action)
        #expect(call.arguments.first == MemberID<TicketClient>(number: 2).tlaValue)
        #expect(try active._recordedAction(call) == step.action)
        #expect(try root._recordedAction(call) == nil)
        let wrong = FormalActionCall(name: call.name, arguments: [MemberID<TicketClient>(number: 1).tlaValue])
        #expect(try active._recordedAction(wrong) == nil)
    }

    @Test("The selected step may query a sibling's enabledness without spending the receipt twice")
    func enablednessDuringRecovery() async throws {
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await #check(EnabledPrefix.self)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("EnabledPrefix crashed in action overflow") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("Expected an overflow")
            return
        }
        #expect(crash.during == "action overflow")
        let path = try #require(report?.trace)
        #expect(path.steps.map(\.action) == [nil, "advance"])
        #expect(path.steps.map { $0.state["value"] } == ["0", "1"])
    }

    // The writer is deliberately given an impossible final edge. Only the replay child can
    // reach that overflow. A corrupt payload must stop even earlier, before its dispatch.
    private static func interruptedChild(lastOccurrence: Int = 1) throws {
        guard let child = ChildSite<EnabledPrefix>(), let directory = child.beginSearch(retaining: true),
              let first = try EnabledPrefix.initialMachines().first else { throw ExplorationError.configurationMismatch }
        var state = first
        try state.step(.advance)
        let script = RecordedChoice(taken: [], sizes: [])
        var writer = Discovery.Writer(maximumStates: 3, directory: directory)
        try writer.append(id: 0, source: nil, slot: 0, occurrence: 1,
                          receipt: DiscoveryReceipt.encode(machine: first, action: nil, occurrence: 1, target: first.snapshot))
        try writer.append(id: 1, source: 0, slot: 2, occurrence: 2,
                          receipt: DiscoveryReceipt.encode(machine: first, action: .advance, occurrence: 2,
                                                           choice: script, target: state.snapshot))
        try writer.append(id: 2, source: 1, slot: 3, occurrence: 1,
                          receipt: DiscoveryReceipt.encode(machine: state, action: .overflow, occurrence: lastOccurrence,
                                                           choice: script, target: first.snapshot))
        child.site("rendering the original report")
        child.source(2)
        withExtendedLifetime(writer) { () -> Void in abort() }
    }

    private static func replay(_ encoded: String) async -> ExitTest.Result? {
        #if compiler(>=6.3)
        return await #expect(processExitsWith: .failure, observing: [\.standardOutputContent]) { [path = encoded as String] in
            _replayDiscovery(path, for: EnabledPrefix.self) { subject, saved, _ in try subject._recordedInitial(saved) }
        }
        #else
        return await _withReplayReceipt(encoded) {
            await #expect(processExitsWith: .failure, observing: [\.standardOutputContent]) {
                _replayDiscovery(_readReplayReceipt(), for: EnabledPrefix.self) { subject, saved, _ in try subject._recordedInitial(saved) }
            }
        }
        #endif
    }

    enum ReplayFault: CaseIterable, Sendable { case corruptByte, wrongOccurrence, secondSignal }

    @Test("A damaged receipt or a second signal preserves only the confirmed prefix and original crash", arguments: ReplayFault.allCases)
    func interruptedReplay(corrupt: ReplayFault) async throws {
        var report: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            report = try await _checkModel(named: "EnabledPrefix", failing: [], maximumStates: 3, location: #_sourceLocation,
                owner: EnabledPrefix.self, reduction: EnabledPrefix._swiftTLAReduction, sentByHolder: nil, checking: {
                    if corrupt == .wrongOccurrence {
                        // The stored bytes and checksum are valid, but the row names occurrence 1.
                        // Dispatching this misplaced receipt would trap in overflow.
                        return await #expect(processExitsWith: .signal(SIGABRT), observing: [\.standardErrorContent]) {
                            try RecoveryPathTests.interruptedChild(lastOccurrence: 2)
                        }
                    }
                    let result = await #expect(processExitsWith: .signal(SIGABRT), observing: [\.standardErrorContent]) {
                        try RecoveryPathTests.interruptedChild()
                    }
                    if corrupt == .corruptByte, let result {
                        do {
                            let site = try #require(CheckSite(from: ChildOutput(result.standardErrorContent).text))
                            let directory = try #require(site.read()?.storage)
                            let inputs = directory.appendingPathComponent("discovery-inputs")
                            guard let reader = SharedDiscovery(reading: directory) else { throw ExplorationError.configurationMismatch }
                            guard let last = reader.receipt(2) else { throw ExplorationError.traceTargetNotReachable }
                            let bytes = try Data(contentsOf: inputs)
                            let range = try #require(bytes.range(of: last))
                            let file = try FileHandle(forWritingTo: inputs)
                            defer { try? file.close() }
                            try file.seek(toOffset: UInt64(range.lowerBound))
                            try file.write(contentsOf: Data([last[0] ^ 1]))
                        } catch { Issue.record(error) }
                    }
                    return result
                }, recovering: {
                    Issue.record("A crash must never restart the check")
                    return nil
                }, replaying: { encoded in
                    let result = await RecoveryPathTests.replay(encoded)
                    switch result?.exitStatus {
                    case .exitCode(CheckChildExit.reported.rawValue) where corrupt != .secondSignal: break
                    case .signal(let signal) where corrupt == .secondSignal && (signal == SIGTRAP || signal == SIGILL): break
                    default: Issue.record("Unexpected replay exit: \(String(describing: result?.exitStatus))")
                    }
                    return result
                })
        } matching: { issue in
            issue.comments.contains { $0.rawValue.hasPrefix("EnabledPrefix crashed in rendering the original report") }
        }
        guard case .crashed(let crash) = report?.outcome else {
            Issue.record("Expected original child crash")
            return
        }
        #expect(crash.signal == "SIGABRT")
        #expect(crash.during == "rendering the original report (source 3, incomplete path)")
        #expect(report?.trace?.steps.map(\.action) == [nil, "advance"])
        #expect(report?.trace?.steps.map { $0.state["value"] } == ["0", "1"])
    }
}
