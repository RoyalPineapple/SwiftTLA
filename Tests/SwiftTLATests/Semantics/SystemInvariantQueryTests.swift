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
                let inspection = ReviewOwner.Inspection(phase: phase, probe: phase == .temporal)
                let resolution = ReviewOwner.Resolution(pending: pending, finished: false)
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
        typealias Machine = _CheckedSubject<ReviewOwner>
        var machine = try Machine(configuredWith: .init())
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

    @Test("The linked till projects the original TotalMap before and after ordering")
    func ownedMap() throws {
        var till = try _CheckedSubject<CallingTill>(configuredWith: .init())
        let saved: TotalMap<Int, CallingTill.Slot> = try till.ownedState.buzzers
        try till.step(.order(buzzer: 2))
        let current: TotalMap<Int, CallingTill.Slot> = try till.ownedState.buzzers
        #expect(saved[1] == .onRack && saved[2] == .onRack)
        #expect(current[1] == .onRack && current[2] == .out)
    }

    @Test("The parent learns about a reply only on delivery")
    func inFlight() throws {
        var machine = try _CheckedSubject<ReplyOwner>(configuredWith: .init())
        #expect(try !machine.satisfies(.awaitingReply))
        try machine.step(.send)
        for _ in 0..<2 {
            let before = machine.snapshot
            #expect(try machine.satisfies(.awaitingReply))
            #expect(try machine.satisfies(.replyRequiresSend))
            #expect(try !machine.ownedState.confirmed)
            #expect(machine.snapshot == before)
            let pending = try #require(before.queues.firstIndex { !$0.pending.isEmpty })
            try machine.step(machine.wires[pending].delivery)
        }
        #expect(try machine.ownedState.confirmed)
        #expect(try !machine.satisfies(.awaitingReply))
        #expect(try machine.satisfies(.replyRequiresSend))
    }

    @Test("Linked storage, private verdicts, goals, aliases and foreign tokens stay out of public queries")
    func hiddenSelectors() throws {
        let models = try String(contentsOf: testSourceFile("../CheckFixtures/SystemInvariantQueryFixtures.swift"), encoding: .utf8)
        let invalid = [
            ("_ = state.device.received", "has no member 'device'"),
            ("_ = try linked.satisfies(.recordedSend)", "has no member 'recordedSend'"),
            ("_ = try linked.satisfiesAll", "property 'satisfiesAll' requires"),
            ("_ = try owner.satisfies(.reviewing)", "has no member 'reviewing'"),
            ("_ = try owner.satisfies(.ConsistentReview)", "has no member 'ConsistentReview'"),
            ("_ = try owner.satisfies(ReviewOwner.Inspection.Invariant.probeWasRequested)", "cannot convert value of type 'ReviewOwner.Inspection.Invariant'")
        ]
        let setup = """
            import SwiftTLA

            @main struct Client {
                static func main() throws {
                    let owner = try _CheckedSubject<ReviewOwner>(configuredWith: .init())
                    let linked = try _CheckedSubject<ReplyOwner>(configuredWith: .init())
                    let state = try linked.ownedState
            """
        let lines = setup.components(separatedBy: "\n")
        let client = (lines + invalid.map { $0.0 } + ["}", "}"]).joined(separator: "\n")
        let build = try runExternalGeneratedConsumer(files: [("Models.swift", models), ("InvalidOwners.swift", client)], run: false)
        try #require(build.status != 0)
        let errors = build.output.split(separator: "\n").filter { $0.contains(": error:") }
        for (index, item) in invalid.enumerated() {
            let atSite = errors.filter { $0.contains("InvalidOwners.swift:\(lines.count + index + 1):") }
            #expect(atSite.contains { $0.contains(item.1) }, "\(item.0) expected \(item.1), got \(atSite)")
        }
    }

    @Test("A dictionary of owned processes preserves its actual IDs")
    func copies() throws {
        var machine = try #require(_CheckedSubject<OwnedShift>.initialMachines(copies: ["workers": 2]).first)
        let ids = MemberID<ShiftWorker>.pool(2)
        try machine.step(.hire(id: ids[1]))
        let projected = try machine.ownedState
        #expect(projected.workers[ids[0]] == nil)
        #expect(projected.workers[ids[1]]?.jobs == 1)
        #expect(projected.finished == 0)
    }

    @Test("A second level of ownership keeps the role path")
    func recursiveProjection() throws {
        var machine = try _CheckedSubject<House>(configuredWith: .init())
        try machine.step(.tap)
        let state = try machine.ownedState
        #expect(state.remote.button.presses == 1)
        #expect(state.room.bulb.lit == 1)
    }
}
