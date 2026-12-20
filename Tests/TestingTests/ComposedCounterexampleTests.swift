import Foundation
import SwiftTLA
import SwiftTLATesting
import Testing

struct ComposedCounterexampleTests {
    @Test("A press queues one ring and a single delivery counts twice")
    func doorbell() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(BrokenDoorbell.self)
        } matching: { $0.comments.contains { $0.rawValue.contains("violated oneChimePerRing") } }
        let report = try #require(finding)
        let steps = try #require(report.trace).steps
        let moves = steps.compactMap { $0.turn?.events.moves }
        #expect(moves.map { $0.map { $0.path + "." + $0.action } } ==
                [[], ["self.press", "self.bellSaid"], ["chime.hear"], ["self.chimeSaid"]])
        #expect(moves.map { $0.map(\.kind) } == [[], [.parent, .handler], [.delivery], [.handler]])
        #expect(moves.flatMap { $0.compactMap { $0.output?.effect } } == ["ring", "heard"])
        #expect(moves.flatMap { $0.compactMap { $0.output?.sender } } == ["bell", "chime"])
        #expect(steps.map { $0.turn?.events.pending.map(\.effect) } == [[], ["hear"], ["heard"], []])
        #expect(steps.map { $0.turn?.events.queued.map(\.effect) } == [[], ["hear"], ["heard"], []])
        #expect(steps.map { $0.turn?.events.delivered.map(\.effect) } == [[], [], ["hear"], ["heard"]])
        #expect(steps.last?.turn?.events.delivered.first?.arguments == [.int(2)])
        #expect(steps.map { $0.state["chime.heard"] } == ["0", "0", "2", "2"])
        let locations = moves.flatMap { $0.compactMap(\.location) }
        #expect(locations.map(\.line) == [22, 26, 10, 33])
        #expect(locations.allSatisfy { $0.fileID.hasSuffix("/ComposedCounterexampleFixtures.swift") })
        #expect(report.description.contains("handle self.bellSaid"))
        #expect(report.description.contains("queued self.hear → chime"))
        #expect(report.description.contains("delivered chime.heard(2) → self"))
        #expect(report.description.contains("try await report.replay(on: BrokenDoorbell.Machine.Actor.self)"))
        let value = try report.replay(on: BrokenDoorbell.Machine.self)
        let actorValue = try await report.replay(on: BrokenDoorbell.Machine.Actor.self)
        #expect(value.snapshot == actorValue.snapshot)
        #expect(look(try actorValue._liveState.$chime.heard) == 2)
        #expect(try !actorValue._liveState.oneChimePerRing)
    }

    @Test("Replay stops at a linked process step before startup can finish")
    func startup() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(InterruptedVisit.self)
        } matching: { $0.comments.contains { $0.rawValue.contains("violated noVisitors") } }
        let report = try #require(finding)
        let steps = try #require(report.trace).steps
        #expect(steps.count == 2)
        let events = try #require(steps.last?.turn?.events)
        #expect(events.moves.map(\.path) == ["visit"])
        #expect(events.moves.map(\.action) == ["arrive"])
        #expect(events.moves.first?.location?.line == 244)
        #expect(events.pending.map(\.effect) == ["arrived"])
        let actorValue = try await report.replay(on: InterruptedVisit.Machine.Actor.self)
        #expect(look(try actorValue._liveState.$visit.visits) == 1)
        #expect(try actorValue._liveState.chime.heard == 0)
        #expect(try !actorValue.isIdle)
    }

    @Test("A nested delivery retains both member paths")
    func nested() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(Entrance.self)
        } matching: { $0.comments.contains { $0.rawValue.contains("violated door.oneChimePerRing") } }
        let report = try #require(finding)
        let steps = try #require(report.trace).steps
        #expect(steps.compactMap { $0.turn?.events.moves.first?.path } == ["self", "door.chime", "door"])
        let handlers = steps.flatMap { $0.turn?.events.moves.filter { $0.kind == .handler } ?? [] }
        #expect(handlers.map(\.path) == ["door", "door"])
        #expect(handlers.compactMap { $0.output?.sender } == ["door.bell", "door.chime"])
        let delivered = try #require(steps.last?.turn?.events.delivered.first)
        #expect(delivered.sender == "door.chime")
        #expect(delivered.receiver == "door")
        let replay = try await report.replay(on: Entrance.Machine.Actor.self)
        #expect(look(try replay._liveState.door.$chime.heard) == 2)
    }

    @Test("The payload and the configuration survive the child process")
    func configuration() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(ConfiguredLink.self, configuration: .init(value: 2))
        } matching: { $0.comments.contains { $0.rawValue.contains("violated empty") } }
        let report = try #require(finding)
        let steps = try #require(report.trace).steps
        #expect(steps.compactMap { $0.turn?.events.pending.first?.arguments } == [[.int(2)]])
        #expect(steps.last?.turn?.events.delivered.first?.arguments == [.int(2)])
        let replay = try await report.replay(on: ConfiguredLink.Machine.Actor.self, configuration: .init(value: 2))
        #expect(look(try replay._liveState.$sink.last) == 2)
        do {
            _ = try report.replay(on: ConfiguredLink.Machine.self, configuration: .init(value: 1))
            Issue.record("Replay accepted another configuration")
        } catch CounterexampleReplayError.configurationMismatch(step: 0) {}
    }

    @Test("Handling one of two identical messages leaves the other in flight")
    func identicalMessage() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(EchoLink.self)
        } matching: { $0.comments.contains { $0.rawValue.contains("violated noEcho") } }
        let report = try #require(finding)
        let steps = try #require(report.trace).steps
        let events = try #require(steps.last?.turn?.events)
        #expect(events.delivered.map(\.effect) == ["ping"])
        #expect(events.queued.isEmpty)
        #expect(events.pending == events.delivered)
        #expect(steps.dropLast().last?.turn?.events.pending == events.delivered + events.pending)
        let replay = try await report.replay(on: EchoLink.Machine.Actor.self)
        #expect(try replay._liveState.echoed)
    }

    @Test("Replay takes the recorded outcome of a choice in the receiver")
    func choice() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(UnreliableDoorbell.self)
        } matching: { $0.comments.contains { $0.rawValue.contains("violated once") } }
        let report = try #require(finding)
        let value = try report.replay(on: UnreliableDoorbell.Machine.self)
        let replay = try await report.replay(on: UnreliableDoorbell.Machine.Actor.self)
        #expect(value.snapshot == replay.snapshot)
        #expect(look(try replay._liveState.$chime.heard) == 2)
    }

    @Test("Two grants are in flight at once and exchanging the deliveries changes the trace")
    func twoPeers() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(SplitLease.self)
        } matching: { $0.comments.contains { $0.rawValue.contains("violated exclusive") } }
        let report = try #require(finding)
        let steps = try #require(report.trace).steps
        #expect(steps.map { $0.turn?.events.moves.map { $0.path + "." + $0.action } } ==
                [[], ["self.issue"], ["left.grant"], ["right.grant"]])
        #expect(steps.compactMap { $0.turn?.events.moves.first?.location?.line } == [58, 47, 47])
        #expect(steps.map { $0.turn?.events.pending.map(\.receiver) } == [[], ["left", "right"], ["right"], []])
        #expect(steps.map { $0.turn?.events.delivered.map(\.receiver) } == [[], [], ["left"], ["right"]])
        let value = try report.replay(on: SplitLease.Machine.self)
        let actorValue = try await report.replay(on: SplitLease.Machine.Actor.self)
        #expect(value.snapshot == actorValue.snapshot)
        #expect(try !actorValue._liveState.exclusive)

        var reversed = try SplitLease.Machine.makeMachine()
        try reversed.step(.issue)
        try reversed.step(.deliver_self__send_right)
        #expect(look(try reversed._liveState.$right.ownsLease))
        #expect(!look(try reversed._liveState.$left.ownsLease))
        try reversed.step(.deliver_self__send_left)
        #expect(reversed.snapshot == actorValue.snapshot)

        // Exchange the executable calls while keeping the original expected arrivals. Both calls are enabled.
        var encoded = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any])
        var trace = try #require(encoded["trace"] as? [String: Any])
        var rows = try #require(trace["steps"] as? [[String: Any]])
        var left = try #require(rows[2]["turn"] as? [String: Any])
        var right = try #require(rows[3]["turn"] as? [String: Any])
        swap(&left["call"], &right["call"])
        rows[2]["turn"] = left
        rows[3]["turn"] = right
        trace["steps"] = rows
        encoded["trace"] = trace
        let changed = try JSONDecoder().decode(SwiftTLATesting.CheckReport.self, from: JSONSerialization.data(withJSONObject: encoded))
        do {
            _ = try await changed.replay(on: SplitLease.Machine.Actor.self)
            Issue.record("Accepted the other peer's delivery")
        } catch CounterexampleReplayError.turnMismatch(step: 2) {}
    }

    @Test("A fair retry loop crosses the two peers and delivers the closing ping")
    func repeatingProtocol() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(EndlessRetry.self)
        } matching: { $0.comments.contains { $0.rawValue.contains("violated finishes") } }
        let report = try #require(finding)
        let trace = try #require(report.trace)
        #expect(trace.cycleStart == 4)
        #expect(trace.steps.map { $0.turn?.events.pending.map(\.effect) } ==
                [[], ["begin"], ["ping"], ["reply"], ["pong"], ["acknowledge"], ["ping"], ["reply"], ["pong"]])
        #expect(trace.steps.map { $0.turn?.events.delivered.map(\.receiver) } ==
                [[], [], ["client"], ["self"], ["server"], ["self"], ["client"], ["self"], ["server"]])
        #expect(trace.steps.compactMap { $0.turn?.events.moves.first?.action } ==
                ["begin", "begin", "clientSaid", "reply", "serverSaid", "acknowledge", "clientSaid", "reply"])
        #expect(report.description.contains("returns to state 4"))
        let value = try report.replay(on: EndlessRetry.Machine.self)
        let actorValue = try await report.replay(on: EndlessRetry.Machine.Actor.self)
        #expect(value.snapshot == actorValue.snapshot)
        #expect(look(try actorValue._liveState.$client.waiting))
        #expect(try !actorValue.isIdle)
    }
}
