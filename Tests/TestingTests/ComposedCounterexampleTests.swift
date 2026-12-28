@testable import CheckFixtures
import Foundation
@testable import SwiftTLA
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
        #expect(report.description.contains("delivered chime.heard(count: 2) → self"))
    }

    @Test("An array keeps its order through a linked action and its reply")
    func checkedPayload() async throws {
        let report = try await #check(BatchRoundTrip.self, claims: \.noReply, failing: \.noReply)
        let events = try #require(report.trace).steps.compactMap { $0.turn?.events }
        #expect(events.map { $0.pending.map(\.effect) } == [[], ["echo"], ["echoed"], []])
        let queued = events.flatMap(\.queued)
        let pair = TLAValue.tuple([.int(2), .int(1)])
        #expect(queued.map(\.arguments) == [[pair], [pair]])
        #expect(events.flatMap(\.pending) == queued)
        #expect(events.flatMap(\.delivered) == queued)
        #expect(events.last?.moves.first?.output == queued.last)
    }

    @Test("Two owned handlers run in order inside a single press, with no messages in flight")
    func ownedCascade() async throws {
        let report = try await #check(OwnedCascade.self, failing: \.oneConfirmation)
        let steps = try #require(report.trace).steps
        #expect(steps.count == 2)
        let events = try #require(steps.last?.turn?.events)
        #expect(events.moves.map(\.action) == ["press", "bellSaid", "chimeSaid"])
        #expect(events.moves.compactMap { $0.output?.effect } == ["ring", "heard"])
        #expect(events.queued.isEmpty && events.delivered.isEmpty && events.pending.isEmpty)
    }

    @Test("A trace stops at a linked process step before startup can finish")
    func startup() async throws {
        let report = try await #check(InterruptedVisit.self, claims: \.noVisitors, failing: \.noVisitors)
        let steps = try #require(report.trace).steps
        #expect(steps.count == 2)
        let events = try #require(steps.last?.turn?.events)
        #expect(events.moves.map(\.path) == ["visit"])
        #expect(events.moves.map(\.action) == ["arrive"])
        let location = try #require(events.moves.first?.location)
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/ChildProcessCheckFixtures.swift")
        #expect(URL(fileURLWithPath: location.fileID).lastPathComponent == fixture.lastPathComponent)
        let lines = try String(contentsOf: fixture, encoding: .utf8).components(separatedBy: "\n")
        // StuckVisit also declares arrive(). Check the exact step on the linked owner.
        let owner = try #require(lines.firstIndex(of: "struct FinishingVisit {"))
        let step = try #require(lines[owner...].firstIndex { $0.contains("func arrive()") })
        #expect(location.line == step + 1)
        #expect(events.pending.map(\.effect) == ["arrived"])
    }

    @Test("A parent with only handlers can relay a linked output to another member")
    func relay() async throws {
        let report = try await #check(VisitRelay.self, claims: \.noLease, failing: \.noLease)
        let steps = try #require(report.trace).steps
        #expect(steps.compactMap { $0.turn?.events.moves.first?.action } == ["arrive", "visitSaid", "grant", "peerSaid"])
        #expect(steps.compactMap { $0.turn?.events.delivered.first?.sender } == ["visit", "self", "peer"])
        #expect(steps.compactMap { $0.turn?.events.delivered.first?.receiver } == ["self", "peer", "self"])
    }

    @Test("A nested delivery retains both member paths")
    func nested() async throws {
        let report = try await #check(Entrance.self, claims: \.door.oneChimePerRing, failing: \.door.oneChimePerRing)
        let steps = try #require(report.trace).steps
        #expect(steps.compactMap { $0.turn?.events.moves.first?.path } == ["self", "door.chime", "door"])
        let handlers = steps.flatMap { $0.turn?.events.moves.filter { $0.kind == .handler } ?? [] }
        #expect(handlers.map(\.path) == ["door", "door"])
        #expect(handlers.compactMap { $0.output?.sender } == ["door.bell", "door.chime"])
        let delivered = try #require(steps.last?.turn?.events.delivered.first)
        #expect(delivered.sender == "door.chime")
        #expect(delivered.receiver == "door")
    }

    @Test("Delivering an action to a composed member runs its inline handler in the same turn")
    func linkedEntrance() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(LinkedEntrance.self)
        } matching: { $0.comments.contains { $0.rawValue.contains("violated door.oneChimePerRing") } }
        let report = try #require(finding)
        let steps = try #require(report.trace).steps
        #expect(steps.map { $0.turn?.events.moves.map { $0.path + "." + $0.action } } ==
                [[], ["self.press"], ["door.press", "door.bellSaid"], ["door.chime.hear"], ["door.chimeSaid"]])
        #expect(steps.flatMap { $0.turn?.events.moves.compactMap { $0.location?.line } ?? [] }.suffix(4) == [22, 26, 10, 33])
    }

    @Test("The payload and the configuration survive the child process")
    func configuration() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(ConfiguredLink.self, configuration: .init(value: 2))
        } matching: { $0.comments.contains { $0.rawValue.contains("violated sink.empty") } }
        let report = try #require(finding)
        let steps = try #require(report.trace).steps
        #expect(steps.compactMap { $0.turn?.events.pending.first?.arguments } == [[.int(2)]])
        #expect(steps.last?.turn?.events.delivered.first?.arguments == [.int(2)])
    }

    @Test("Handling one of two identical messages leaves the other in flight")
    func identicalMessage() async throws {
        let report = try await #check(EchoLink.self, claims: \.noEcho, failing: \.noEcho)
        let steps = try #require(report.trace).steps
        let events = try #require(steps.last?.turn?.events)
        #expect(events.delivered.map(\.effect) == ["ping"])
        #expect(events.queued.isEmpty)
        #expect(events.pending == events.delivered)
        #expect(steps.dropLast().last?.turn?.events.pending == events.delivered + events.pending)
    }

    @Test("Two grants are in flight at once and exchanging the deliveries changes the trace")
    func twoPeers() async throws {
        let report = try await #check(SplitLease.self, claims: \.exclusive, failing: \.exclusive)
        let steps = try #require(report.trace).steps
        let moves = steps.compactMap { $0.turn?.events.moves.first }
        #expect(steps.count == 6)
        #expect(moves.map { $0.path + "." + $0.action } ==
            ["self.issue", "left.grant", "self.leftSaid", "right.grant", "self.rightSaid"])
        #expect(moves.compactMap { $0.location?.line } == [63, 49, 70, 49, 77])
        #expect(steps[1].turn?.events.pending.map(\.receiver) == ["left", "right"])
        #expect(steps.compactMap { $0.turn?.events.delivered.first?.receiver } == ["left", "self", "right", "self"])
        #expect(steps.last?.turn?.events.pending.isEmpty == true)
        var reversed = try SplitLease.Machine.makeMachine()
        try reversed.step(.issue)
        try reversed.step(.deliver_self__send_right)
        #expect(try reversed._liveState.$right.member.ownsLease)
        #expect(try !reversed._liveState.$left.member.ownsLease)
        try reversed.step(.deliver_right_outputs)
        try reversed.step(.deliver_self__send_left)
        try reversed.step(.deliver_left_outputs)
    }

    @Test("A fair retry loop crosses both peers and returns to a waiting pong")
    func repeatingProtocol() async throws {
        var finding: SwiftTLATesting.CheckReport?
        try await withKnownIssue {
            finding = try await #check(EndlessRetry.self)
        } matching: { $0.comments.contains { $0.rawValue.contains("violated client.finishes") } }
        let report = try #require(finding)
        let trace = try #require(report.trace)
        #expect(report.exploredKeys == nil)
        #expect(report.linkedRoles?.allSatisfy { $0.fallback == "selected evidence requires concrete states" } == true)
        #expect(trace.cycleStart == 4)
        #expect(trace.steps.map { $0.turn?.events.pending.map(\.effect) } ==
                [[], ["begin"], ["ping"], ["reply"], ["pong"], ["acknowledge"], ["ping"], ["reply"], ["pong"]])
        #expect(trace.steps.map { $0.turn?.events.delivered.map(\.receiver) } ==
                [[], [], ["client"], ["self"], ["server"], ["self"], ["client"], ["self"], ["server"]])
        #expect(trace.steps.compactMap { $0.turn?.events.moves.first?.action } ==
                ["begin", "begin", "clientSaid", "reply", "serverSaid", "acknowledge", "clientSaid", "reply"])
        #expect(report.description.contains("returns to state 4"))
    }
}

extension ComposedCounterexampleTests {
    @Test("Handler calls interleave with each ring and refused attempts leave no trace")
    func twoRings() async throws {
        let report = try await #check(TwoRingCascade.self, failing: \.atMostTwo)
        let moves = try #require(report.trace?.steps.last?.turn?.events.moves)
        #expect(moves.map(\.action) == ["press", "bellSaid", "chimeSaid", "bellSaid", "chimeSaid"])
        #expect(moves.compactMap { $0.output?.arguments.first } == [.int(2), .int(4)])
    }
}
