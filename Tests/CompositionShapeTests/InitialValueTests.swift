import SwiftTLA
import Testing

struct InitialValueTests {
    /// Starts are listed in the same order in every run, so the same counterexample is shown first. A `Set` or a
    /// `Dictionary`'s keys iterate in a per-process hash order; `#anyOf` over them lists TLA+'s order instead.
    @Test func aStartFromASetOrDictionaryKeysIsInTLAOrder() {
        let values = Set((0..<64).reversed())
        #expect(_authoredDomain(values) == Array(0..<64))
        let keyed = Dictionary(uniqueKeysWithValues: (0..<64).map { ($0, "\($0)") })
        #expect(_authoredDomain(keyed.keys) == Array(0..<64))
        let tags: Set<String> = ["pear", "apple", "fig", "kiwi", "plum", "date", "lime"]
        #expect(_authoredDomain(tags) == _authoredDomain(Array(tags).sorted()))
    }

    @Test func restoringMixedRolesKeepsBothSelectedChoices() throws {
        let roots = try _CheckedSubject<RestoredBox>.initialMachines()
        try #require(roots.count == 6)
        var selected: [Int] = []
        for root in roots {
            let saved = try root.ownedState
            let model = try root._systemModel()
            #expect(model.mark == saved.mark)
            #expect(model.leaf.value == saved.leaf.value)
            selected.append(model.mark * 2 + model.leaf.value)
        }
        #expect(selected == Array(0...5))
    }

    @Test func networkHolderKeepsItsSelectedValueAcrossAnInputAndDelivery() throws {
        for var machine in try _CheckedSubject<RestoredBox>.initialMachines() {
            let start = try machine.ownedState
            let inputs = try machine.actionCandidates()
            #expect(inputs.filter { $0 == .clear }.count == 1)
            try machine.step(.clear)
            let waiting = try machine.ownedState
            #expect(waiting.mark == start.mark)
            #expect(waiting.leaf.value == 0)
            let deliveries = try machine.actionCandidates().filter { $0 != .clear }
            try #require(deliveries.count == 1)
            let delivery = deliveries[0]
            try machine.step(delivery)
            let delivered = try machine._systemModelForStep()
            #expect(delivered.mark == start.mark)
            #expect(delivered.leaf.value == 0)
            let fields = try machine.describeFieldsForReport(machine.snapshot)
            #expect(fields.contains { $0.name == "bell.rang" && $0.value == "true" })
        }
    }

    @Test("Assigning bound before value in init orders the dependent starts before the sibling choices")
    func orderedAssignmentsWithOwnedChildren() throws {
        let starts = try _CheckedSubject<OrderedChoicePair>.initialMachines()
        let children = [[0, 0], [0, 1], [1, 0], [1, 1]]
        let expected = [[2, 0], [2, 1], [1, 0]].flatMap { prefix in
            children.map { prefix + $0 }
        }
        let rows = try starts.map { machine in
            let state = try machine.ownedState
            return [state.selection.bound, state.selection.value, state.left.value, state.right.value]
        }
        try #require(rows == expected)
        #expect(Set(starts.map(\.snapshot)).count == 12)

        var selected = try #require(starts.last)
        try selected.step(.clearLeft)
        let after = try selected.ownedState
        let target = [1, 0, 0, 1]
        #expect([after.selection.bound, after.selection.value, after.left.value, after.right.value] == target)
        let index = try #require(rows.firstIndex(of: target))
        #expect(selected.snapshot == starts[index].snapshot)
    }

    @Test func eachNestedChoiceKeepsItsOwnConfigurationAndOrder() throws {
        let values = try ChosenStore._initialValues(configuration: .init())
        #expect(!ChosenStore._hasLinkedMembers)
        #expect(values.count == 16)
        #expect(Set(values.map(\.structuralIdentity)).count == 16)
        #expect(values.allSatisfy { $0.shelf.end == 7 && $0.shelf.limit.end == 7 && $0.other.end == 5 })
        // The author's init builds the members first, in declaration order, and then the model's own `#anyOf`.
        // The first choice made varies slowest: the shelf's limit, the shelf's pick, the other limit, the place.
        let rows = values.map { [$0.shelf.limit.value, $0.shelf.pick, $0.other.value, $0.place] }
        #expect(rows == rows.sorted { $0.lexicographicallyPrecedes($1) })
        let machines = try _CheckedSubject<ChosenStore>.initialMachines()
        let recorded = try machines.map { try $0._liveState.structuralIdentity }
        #expect(recorded == values.map(\.structuralIdentity))
    }

    @Test func nestedWrappersKeepChildStartsAndTurnsWithoutAParentMachine() throws {
        func requireModel<Value: SwiftTLA.Model>(_: Value.Type) where Value.StepInput == ReadOnlyStore.StepInput {}
        requireModel(ReadOnlyStore.self)
        let roots = try ReadOnlyStore._initialValues(configuration: .init())
        try #require(roots.count == 2)
        #expect(roots.map(\.shelf.limit.value) == [0, 1])
        var root = roots[0]
        let turns = root._turnList
        try #require(turns.count == 3)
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

extension InitialValueTests {
    @Test("The holder passes settings in init order and assigns a choice to its own _selected field")
    func reorderedSettingsAndSelectedField() throws {
        let shelves = try ReorderedShelf._initialValues(configuration: .init(a: 3, b: 7))
        let rows = shelves.map { [$0.a, $0.b, $0.field._selected, $0.leaf.value] }
        #expect(rows == [[3, 7, 3, 0], [3, 7, 3, 1], [3, 7, 7, 0], [3, 7, 7, 1]])
    }
}
