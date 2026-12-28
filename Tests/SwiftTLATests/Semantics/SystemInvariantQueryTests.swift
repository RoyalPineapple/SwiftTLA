@testable import CheckFixtures
import Foundation
import Testing
@testable import SwiftTLA

struct SystemInvariantQueryTests {
    @Test("Four of eight possible pairs agree that a review is under way")
    func ownedPairs() throws {
        var valid = 0
        for phase in ReviewOwner.Inspection.Phase.allCases {
            for pending in [false, true] {
                let inspection = ReviewOwner.Inspection.State(phase: phase, probe: phase == .temporal)
                let resolution = ReviewOwner.Resolution.State(pending: pending, finished: false)
                let state = ReviewOwner.OwnedState(inspection: inspection, resolution: resolution)
                let expected = pending == (phase != .idle)
                #expect(inspection.satisfies(.probeWasRequested))
                #expect(resolution.satisfies(.pendingIsUnfinished))
                #expect(state.satisfies(.exactlyOneReview) == expected)
                let model = ReviewOwner(inspection: .init(phase: phase, probe: phase == .temporal),
                    resolution: .init(pending: pending, finished: false))
                #expect(model.satisfies(.exactlyOneReview) == expected)
                #expect(state.satisfies(.`continue`) == (!pending || phase != .idle))
                #expect(model.satisfies(.`continue`) == (!pending || phase != .idle))
                if state.satisfies(.exactlyOneReview) { valid += 1 }
            }
        }
        #expect(valid == 4)
    }

    @Test("The parent observes a settled step and the complete machine reports the failing child's role")
    func settledOwner() throws {
        typealias Machine = ReviewOwner.Interleaving
        var machine = try Machine.makeMachine()
        #expect(try machine.satisfiesAll)
        try machine.step(.begin)
        let state = try machine.ownedState
        #expect(state.resolution.pending && state.inspection.phase == .reachability)
        let ownerSelector: ReviewOwner.Invariant = .exactlyOneReview
        #expect(try machine.satisfies(ownerSelector))
        #expect(state.satisfies(ownerSelector))
        #expect(try machine.satisfiesAll)
        #expect(Machine.formalPropertyNames[.exactlyOneReview] == "ConsistentReview")
        #expect(Machine.claimSwiftNames[.exactlyOneReview] == "exactlyOneReview")
        #expect(try machine.satisfies(ReviewOwner.Invariant.`continue`))
        #expect(Machine.formalPropertyNames[.`continue`] == "ReviewHasStarted")
        #expect(Machine.claimSwiftNames[.`continue`] == "continue")

        try machine.step(.probeEarly)
        let snapshot = machine.snapshot
        #expect(try machine.satisfies(.exactlyOneReview))
        #expect(try machine.satisfies(.activeNeedsResolution))
        #expect(try !machine.satisfiesAll)
        let failures = try machine.violatedInvariants(checking: Set(Machine.invariantProperties), atLevel: 0)
        #expect(failures == [.inspection(.probeWasRequested)])
        #expect(machine.snapshot == snapshot)
    }

    @Test("The parent learns about a reply only on delivery")
    func inFlight() throws {
        var machine = try ReplyOwner.Machine.makeMachine()
        #expect(try !machine.satisfies(.awaitingReply))
        try machine.step(.send)
        for _ in 0..<2 {
            let before = machine.snapshot
            #expect(try machine.satisfies(.awaitingReply))
            #expect(try machine.satisfies(.replyRequiresSend))
            #expect(try !machine.ownedState.own.confirmed)
            #expect(machine.snapshot == before)
            let pending = try #require(before.queues.firstIndex { !$0.isEmpty })
            try machine.step(machine.wires[pending].delivery)
        }
        #expect(try machine.ownedState.own.confirmed)
        #expect(try !machine.satisfies(.awaitingReply))
        #expect(try machine.satisfies(.replyRequiresSend))
    }

    @Test("Linked storage, private verdicts, goals, aliases and foreign tokens stay out of public queries")
    func hiddenSelectors() throws {
        let models = try String(contentsOf: testSourceFile("../CheckFixtures/SystemInvariantQueryFixtures.swift"), encoding: .utf8)
        let client = """
            import SwiftTLA

            @main struct Client {
                static func main() throws {
                    let owner = try ReviewOwner.Machine.makeMachine()
                    let linked = try ReplyOwner.Machine.makeMachine()
                    let state = try linked.ownedState
                    _ = state.device.received
                    _ = try linked.satisfies(.recordedSend)
                    _ = try linked.satisfiesAll
                    _ = try owner.satisfies(.reviewing)
                    _ = try owner.satisfies(.ConsistentReview)
                    _ = try owner.satisfies(ReviewOwner.Inspection.Invariant.probeWasRequested)
                }
            }
            """
        let build = try runExternalGeneratedConsumer(files: [("Models.swift", models), ("InvalidOwners.swift", client)], run: false)
        try #require(build.status != 0)
        for (index, line) in client.components(separatedBy: "\n").enumerated() where line.contains("_ = ") {
            #expect(build.output.contains("InvalidOwners.swift:\(index + 1):"), "\(line)\n\(build.output)")
        }
    }

    @Test("A dictionary of owned processes preserves its actual IDs")
    func copies() throws {
        var machine = try #require(OwnedShift.Machine.initialMachines(copies: ["workers": 2]).first)
        let ids = MemberID<ShiftWorker>.pool(2)
        try machine.step(.hire(id: ids[1]))
        let projected = try machine.ownedState
        #expect(projected.workers[ids[0]] == nil)
        #expect(projected.workers[ids[1]]?.jobs == 1)
        #expect(projected.own.finished == 0)
    }

    @Test("A second level of ownership keeps the role path")
    func recursiveProjection() throws {
        var machine = try House.Machine.makeMachine()
        try machine.step(.tap)
        let state = try machine.ownedState
        #expect(state.remote.button.presses == 1)
        #expect(state.room.bulb.lit == 1)
    }
}
