@testable import SwiftTLA
import SwiftTLAMacros
import Testing

/// A counter that counts first and then says no past two: its step refuses after it writes.
@TLAModel
struct LateCounter {
    private(set) var count = 0

    @Action mutating func bump() throws {
        count += 1
        try #when(count <= 2)
    }
}

/// A holder that writes its own field, then calls a member that may say no.
@TLAModel
struct LatePresses {
    @Owned private(set) var counter = LateCounter()
    private(set) var presses = 0

    @Action mutating func press() throws {
        presses += 1
        try counter.bump()
    }

    @Invariant var everyPressCounted: Bool { presses == counter.count }
}

/// A step that refuses after it writes runs in place on the struct and puts the struct back when it refuses, as the
/// check takes it: the step is not there.
@Suite("A step that refuses after a write runs in place and is undone")
struct UndoInPlaceTests {
    @Test func aModelsLateRefusalLeavesItAsItWas() {
        var model = LateCounter()
        let first = model._apply(.bump), second = model._apply(.bump), third = model._apply(.bump)
        #expect(first && second && !third)
        #expect(model.count == 2)
    }

    @Test func aHoldersOwnWriteIsUndoneWhenItsMemberSaysNo() {
        var model = LatePresses()
        let first = model._apply(.press), second = model._apply(.press), third = model._apply(.press)
        #expect(first && second && !third)
        #expect(model.presses == 2 && model.counter.count == 2)
    }

    @Test func theCheckAndTheMachineAgree() throws {
        let report = try CheckRequest<LatePresses.Machine>("late presses",
            checking: Set(LatePresses.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return }
        #expect(graph.states.count == 3, "\(report)")
        var machine = try LatePresses.Machine.makeMachine()
        _ = try machine.send(.press)
        _ = try machine.send(.press)
        #expect(throws: (any Error).self) { _ = try machine.send(.press) }
    }
}
