@_spi(Checking) @testable import SwiftTLA
import Testing

struct DroppedOutputTests {
    @Test func aConsumedOutputKeepsTheTurnEnabledWithoutBlockingInput() throws {
        var listener = LoopListener()
        listener.start(forward: false, record: false)
        let turn = try #require(listener._turnList.first)
        let before = listener.structuralIdentity
        let ran = try listener._take(turn, includeStutters: true)
        #expect(ran)
        #expect(listener.structuralIdentity == before)
        #expect(listener._said.isEmpty)
        let moved = try listener._take(turn, includeStutters: false)
        #expect(!moved)
        #expect(listener.structuralIdentity == before)
        #expect(listener._said.isEmpty)

        let machine = try _CheckedSubject<LoopListener>(configuredWith: .init())._systemStored(listener)
        #expect(try !machine.isIdle)
        #expect(try !machine._systemModel().isIdle)
        #expect(try machine.isEnabled(.accept))
        let row = try machine.siteBindings(1)
        try #require(row.count == 1)
        #expect(row[0].member.snapshot == machine.snapshot)
        #expect(row[0].requests.isEmpty)
        let visible = try machine.successors()
        #expect(!visible.contains { $0.action == row[0].action })
        #expect(visible.contains { $0.action == .accept })
        var visibleSteps = 0
        try machine.visitSite(1, on: machine.row, for: nil, services: nil) { event in
            if case .step(let step) = event, step.visible { visibleSteps += 1 }
            return true
        }
        #expect(visibleSteps == 0)
    }

    @Test func anEscapingOutputOrAHandlerWriteCompetesWithInput() throws {
        for forward in [true, false] {
            var listener = LoopListener()
            listener.start(forward: forward, record: !forward)
            let machine = try _CheckedSubject<LoopListener>(configuredWith: .init())._systemStored(listener)
            #expect(try machine.isEnabled(.accept))
            let row = try machine.steps().filter { $0.action == .accept || $0.inside == 1 }
            try #require(row.count == 2)
            #expect(row[0].action == .accept && row[0].outputs.isEmpty)
            let accepted = try row[0].successor._systemModelForStep()
            #expect(accepted.accepted && !accepted.heard)
            #expect(row[1].inside == 1)
            let delivered = try row[1].successor._systemModelForStep()
            #expect(!delivered.accepted && delivered.heard == !forward)
            #expect(row[1].outputs.map(\.baseName) == (forward ? ["heard"] : []))

            let turn = try #require(listener._turnList.first)
            let moved = try listener._take(turn, includeStutters: false)
            #expect(moved)
            #expect(listener._said == (forward ? [.heard] : []))
            #expect(listener.heard == !forward)
            if !forward {
                let repeated = try listener._take(turn, includeStutters: false)
                #expect(!repeated)
            }
        }
    }
}
