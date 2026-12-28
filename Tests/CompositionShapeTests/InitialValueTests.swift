import SwiftTLA
import Testing

struct InitialValueTests {
    @Test func aNestedIntegerDefaultCannotSpendItsParentSlot() throws {
        // Both children run before the owner's default. All four fields are Int.
        let root = SwiftTLA._withInitialBindings([SwiftTLA._InitialBinding(1)]) { ChosenStore() }
        #expect(root.place == 1)
        #expect(root.shelf.pick == 0)
        #expect(root.shelf.limit.value == 0)
        #expect(root.other.value == 0)

        // The child's own default now takes that binding. Its written initializer
        // then constructs a grandchild, whose start belongs to the grandchild.
        let child = SwiftTLA._withInitialBindings([SwiftTLA._InitialBinding(1)]) { ChosenShelf(end: 7) }
        #expect(child.pick == 1)
        #expect(child.limit.value == 0)
    }

    @Test func eachNestedChoiceKeepsItsOwnConfigurationAndOrder() throws {
        let values = try ChosenStore._initialValues(configuration: .init())
        #expect(!ChosenStore._hasLinkedMembers)
        #expect(values.count == 16)
        #expect(Set(values.map(\.structuralIdentity)).count == 16)
        #expect(values.allSatisfy { $0.shelf.end == 7 && $0.shelf.limit.end == 7 && $0.other.end == 5 })
        let rows = values.map { $0.place * 8 + $0.shelf.pick * 4 + $0.shelf.limit.value * 2 + $0.other.value }
        #expect(rows == Array(0...15))
        let machines = try ChosenStore.Machine.initialMachines()
        let recorded = try machines.map { try $0._liveState.structuralIdentity }
        #expect(recorded == values.map(\.structuralIdentity))
    }

    @Test func nestedWrappersKeepChildStartsAndTurnsWithoutAParentMachine() throws {
        func requireModel<Value: SwiftTLA.Model>(_: Value.Type) where Value.StepInput == ReadOnlyStore.StepInput {}
        requireModel(ReadOnlyStore.self)
        let roots = try ReadOnlyStore._initialValues(configuration: .init())
        try #require(roots.count == 2)
        #expect(roots.map(\.shelf.limit.value) == [0, 1])
        #expect(ReadOnlyStore._holdsTurnState)
        var root = roots[0]
        let turns = root._turnList
        try #require(turns.count == 3)
        #expect(turns.allSatisfy(ReadOnlyStore._holdsActions))
        for turn in turns {
            let action = try #require(ReadOnlyStore._ownedAction(turn))
            let accepted = root._apply(action)
            #expect(!accepted)
            let taken = root._take(turn)
            try #require(taken)
        }
        #expect(root.shelf.reader.observed == 2)
        #expect(root.shelf.reader.value == 9)
        #expect(root.structuralIdentity != roots[0].structuralIdentity)
        #expect(root._linkedFormal != roots[0]._linkedFormal)
        #expect(roots[0].shelf.reader.value == 2)
        #expect(root._finished)
    }

    @Test func aHolderWithOnlySettingsStillBuildsItsWholeValue() throws {
        let starts = try NumberedShelf._initialValues(configuration: .init(number: 7))
        let shelf = try #require(starts.first)
        #expect(starts.count == 1)
        #expect(shelf.number == 7)
        #expect(!shelf.lamp.on)
    }

    @Test func turnStateAndMembershipComeFromTheValue() throws {
        var room = try #require(try LampRoom._initialValues(configuration: .init()).first)
        let before = room.structuralIdentity
        #expect(room._turnList.isEmpty)
        let accepted = room._apply(.flip)
        #expect(accepted)
        #expect(room.shelf.lamp.on)
        #expect(room.structuralIdentity != before)
        #expect(StartingDesk._hasLinkedMembers)
        #expect(!LampRoom._hasLinkedMembers)
    }
}
