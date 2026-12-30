@testable import SwiftTLA
import Testing

struct ModelIdentityTests {
    /// A generic caller can intern authored values, including models without an authored Hashable conformance.
    private func distinct<M: Model & _HeldFields>(_ values: [M]) -> Int {
        Set(values.map(\.structuralIdentity)).count
    }

    /// Count visits, including any field reached after the first mismatch.
    private struct LimitComparison: _HeldFieldVisitor {
        typealias Root = StartingLimit
        typealias Failure = Never
        typealias Sink = _NativeProjectionCollector
        var comparison: _HeldEquality<StartingLimit>
        var visits = 0
        var finished: Bool { comparison.finished }

        mutating func field<Value: Hashable>(
            _ token: TLAStateProjection.Token, _ read: (Root) -> Value,
            _ write: (Value, inout Sink) throws -> Void
        ) {
            visits += 1
            comparison.field(token, read, write)
        }

        mutating func setting<Value: Hashable>(_ read: (Root) -> Value) {
            visits += 1
            comparison.setting(read)
        }
    }

    @Test func stopsAtFirstDifferentField() {
        let start = StartingLimit(end: 2, value: 0)
        func compare(_ other: StartingLimit) -> LimitComparison {
            var walk = LimitComparison(comparison: .init(start, other))
            StartingLimit._heldFields(into: &walk)
            return walk
        }
        let early = compare(StartingLimit(end: 2, value: 1))
        #expect(early.finished && early.visits == 1)
        let late = compare(StartingLimit(end: 3, value: 0))
        #expect(late.finished && late.visits == 2)
        let same = compare(StartingLimit(end: 2, value: 0))
        #expect(!same.finished && same.visits == 2)
    }

    @Test func equalFieldsWithDifferentSettings() {
        let short = StartingLimit(end: 2, value: 0)
        let long = StartingLimit(end: 3, value: 0)
        #expect(distinct([short, long, short]) == 2)
    }

    @Test func aHolderWithoutOwnActionsKeepsItsSettings() {
        let first = NumberedShelf(number: 1)
        let second = NumberedShelf(number: 2)
        #expect(_ownedIdentity(first) == _ownedIdentity(NumberedShelf(number: 1)))
        #expect(_ownedIdentity(first) != _ownedIdentity(second))
    }

    @Test func aLinkedHolderComparesItsOwnFieldsAfterDelivery() throws {
        var network = try _CheckedSubject<T_L1_NNN>(configuredWith: .init())
        let input = try #require(network.wires.first { $0.carried != nil })
        let output = try #require(network.wires.first { $0.carried == nil })
        try network.step(.ring)
        let start = try network._systemModelForStep()
        try network.step(input.delivery)
        #expect(try start._sameTurnState(as: network._systemModelForStep()))
        try network.step(output.delivery)
        let delivered = try network._systemModelForStep()
        #expect(!start.heard && delivered.heard)
        #expect(!start._sameTurnState(as: delivered))
    }

    @Test func processPositionAloneDistinguishesValues() throws {
        let start = OS_OwnWalker()
        var advanced = start
        let first = try #require(advanced._turnList.first)
        let ran = advanced._take(first)
        try #require(ran)
        var moved = start
        moved._swiftTLAPosition = advanced._swiftTLAPosition
        #expect(distinct([start, moved]) == 2)
    }

    @Test func pendingOutputsBelongToTheHolder() {
        let silent = NestedMiddle()
        var pending = silent
        pending._said = [.heard]
        #expect(distinct([silent, pending]) == 2)
        pending._said = []
        #expect(distinct([silent, pending]) == 1)
    }

    @Test func nestedWritesUseTheStructuralKey() throws {
        let original = LampRoom()
        var changed = original
        try changed.step(.flip)
        #expect(distinct([original, changed]) == 2)
        let start = try _CheckedSubject<LampRoom>(configuredWith: .init())
        let after = try start._systemStored(changed)
        let same = try after._systemStored(LampRoom())
        #expect(Set([start.snapshot, after.snapshot, same.snapshot]).count == 2)
        #expect(start.snapshot == same.snapshot)
        #expect(!changed._sameTurnState(as: original))
    }

    @Test func copiesAreKeyedByIDAndIndependentOfInsertionOrder() throws {
        let a = MemberID<M_PNN_Unfair>()
        let b = MemberID<M_PNN_Unfair>()
        var first = T_OC_PNN_Unfair()
        var second = T_OC_PNN_Unfair()
        try first.step(.add(id: a))
        try second.step(.add(id: b))
        #expect(distinct([first, second]) == 2)
        try first.step(.add(id: b))
        try second.step(.add(id: a))
        #expect(distinct([first, second]) == 1)
    }

    @Test func ownedCopiesMayHaveLinkedMembersOfTheirOwn() {
        let a = MemberID<M_PLN>()
        let b = MemberID<M_PLN>()
        let value = M_PLN()
        #expect(_ownedIdentity([a: value]) == _ownedIdentity([a: M_PLN()]))
        #expect(_ownedIdentity([a: value]) != _ownedIdentity([b: value]))
    }
}
