import Testing
import SwiftSyntax
import SwiftTLACompilerSupport
@testable import SwiftTLA
@testable import SwiftTLACompiler

private struct PlainSetSteps: Equatable {
    var members: Set<Int>
    var cursor: Int
    var stride: Int

    init(_ state: InPlaceSetSteps.State) {
        members = Set(Array(state.members))
        cursor = state.cursor
        stride = state.stride
    }

    func applying(_ action: InPlaceSetSteps.Action) -> ExpectedStep<Self> {
        var next = self
        switch action {
        case .insert:
            guard cursor < 6 else { return .disabled }
            next.members.insert(cursor)
            next.cursor = cursor + 1
        case .remove:
            next.members.remove(cursor)
        case .removePresent:
            guard members.contains(cursor) else { return .disabled }
            next.members.remove(cursor)
        case .insertSum:
            switch checkedSum(cursor, stride) {
            case .success(let member): next.members.insert(member)
            case .failure(let reason): return .failure(reason)
            }
        case .rewind:
            guard cursor > 0 else { return .disabled }
            next.cursor = cursor - 1
        }
        return .next(next)
    }
}

private struct PlainDictionarySteps: Equatable {
    var flags: [Bool: Int]
    var rows: [Int: Bool]
    var cursor: Int
    var stride: Int

    init(_ state: InPlaceDictionarySteps.State) {
        flags = Dictionary(uniqueKeysWithValues: state.flags.map { ($0.key, $0.value) })
        rows = Dictionary(uniqueKeysWithValues: state.rows.map { ($0.key, $0.value) })
        cursor = state.cursor
        stride = state.stride
    }

    func applying(_ action: InPlaceDictionarySteps.Action) -> ExpectedStep<Self> {
        var next = self
        switch action {
        case .mark:
            guard cursor < 5 else { return .disabled }
            next.flags[cursor > 2] = cursor
            next.cursor = cursor + 1
        case .markSum:
            switch checkedSum(cursor, stride) {
            case .success(let total): next.flags[cursor > 1] = total
            case .failure(let reason): return .failure(reason)
            }
        case .toggle:
            if rows[cursor] != nil { next.rows[cursor] = cursor > 0 }
        case .probe:
            switch checkedSum(cursor, stride) {
            case .success(let total): if rows[cursor] != nil { next.rows[cursor] = total > 3 }
            case .failure(let reason): return .failure(reason)
            }
        case .rewind:
            guard cursor > 0 else { return .disabled }
            next.cursor = cursor - 1
        }
        return .next(next)
    }
}

private struct PlainPairedSteps: Equatable {
    var members: Set<Int>
    var counts: [Int: Int]
    var log: [Int]
    var cursor: Int
    var stride: Int

    init(_ state: InPlacePairedSteps.State) {
        members = Set(Array(state.members))
        counts = Dictionary(uniqueKeysWithValues: state.counts.map { ($0.key, $0.value) })
        log = state.log.map { $0 }
        cursor = state.cursor
        stride = state.stride
    }

    func applying(_ action: InPlacePairedSteps.Action) -> ExpectedStep<Self> {
        var next = self
        switch action {
        case .record:
            guard cursor < 6 else { return .disabled }
            next.members.insert(cursor)
            if counts[cursor] != nil { next.counts[cursor] = cursor + 1 }
            next.cursor = cursor + 1
        case .retire:
            guard members.contains(cursor) else { return .disabled }
            next.members.remove(cursor)
            next.log.append(cursor)
        case .recordSum:
            switch checkedSum(cursor, stride) {
            case .success(let member):
                guard cursor != 0 else { return .failure(.divisionByZero) }
                next.members.insert(member)
                if counts[cursor] != nil { next.counts[cursor] = 1 / cursor }
            case .failure(let reason): return .failure(reason)
            }
        case .rewind:
            guard cursor > 0 else { return .disabled }
            next.cursor = cursor - 1
        }
        return .next(next)
    }
}

private struct PlainPayloadSteps: Equatable {
    var members: Set<Int>
    var counts: [Int: Int]
    var stride: Int

    init(_ state: InPlacePayloadSteps.State) {
        members = Set(Array(state.members))
        counts = Dictionary(uniqueKeysWithValues: state.counts.map { ($0.key, $0.value) })
        stride = state.stride
    }

    /// Every payload the walk tries, including values outside each action's domain.
    static var actions: [InPlacePayloadSteps.Action] {
        var actions: [InPlacePayloadSteps.Action] = []
        for value in -1...4 {
            actions += [.put(value: value), .take(value: value), .putSum(value: value)]
        }
        for key in -1...3 {
            for amount in 0...3 { actions.append(.tally(key: key, amount: amount)) }
        }
        return actions
    }

    func applying(_ action: InPlacePayloadSteps.Action) -> ExpectedStep<Self> {
        var next = self
        switch action {
        case .put(let value):
            guard (0...3).contains(value) else { return .disabled }
            next.members.insert(value)
        case .take(let value):
            guard (0...3).contains(value), members.contains(value) else { return .disabled }
            next.members.remove(value)
        case .tally(let key, let amount):
            guard (0...2).contains(key), (1...2).contains(amount) else { return .disabled }
            if counts[key] != nil { next.counts[key] = amount }
        case .putSum(let value):
            guard (0...3).contains(value) else { return .disabled }
            switch checkedSum(stride, value) {
            case .success(let member): next.members.insert(member)
            case .failure(let reason): return .failure(reason)
            }
        }
        return .next(next)
    }
}

private struct PlainArraySteps: Equatable {
    var row: [Int]
    var cursor: Int
    var partner: Int
    var stride: Int

    init(_ state: InPlaceArraySteps.State) {
        row = state.row.map { $0 }
        cursor = state.cursor
        partner = state.partner
        stride = state.stride
    }

    /// The zero-based position of a one-based model index, or the failure a read of that index gives.
    private func position(_ index: Int) -> Result<Int, NativeMachineEvaluationError> {
        (1...row.count).contains(index) ? .success(index - 1) : .failure(.indexOutOfBounds(index: index, count: row.count))
    }

    func applying(_ action: InPlaceArraySteps.Action) -> ExpectedStep<Self> {
        var next = self
        do {
            switch action {
            case .replace:
                next.row[try position(cursor).get()] = cursor * 10
            case .replaceSum:
                // The new value is evaluated before the index is checked.
                let value = try checkedSum(cursor, stride).get()
                next.row[try position(cursor).get()] = value
            case .copyNext:
                let value = row[try position(cursor + 1).get()]
                next.row[try position(cursor).get()] = value
            case .swap:
                let first = try position(cursor).get()
                next.row.swapAt(first, try position(partner).get())
            case .swapSum:
                let second = try checkedSum(cursor, stride).get()
                let first = try position(partner).get()
                next.row.swapAt(first, try position(second).get())
            case .replaceOrSwap:
                if partner < 2 {
                    next.row[try position(cursor).get()] = partner + 20
                } else {
                    let first = try position(cursor).get()
                    next.row.swapAt(first, try position(partner).get())
                }
            case .advance:
                guard cursor < 4 else { return .disabled }
                next.cursor = cursor + 1
            case .rewind:
                guard cursor > 0 else { return .disabled }
                next.cursor = cursor - 1
            case .follow:
                next.partner = cursor
            }
        } catch {
            return .failure(error)
        }
        return .next(next)
    }
}

struct InPlaceCollectionStepTests {
    private let fixtures = "InPlaceCollectionStepFixtures.swift"

    @Test("a one-member set insert or remove steps like plain Swift, through send and through successors")
    func setSteps() throws {
        typealias Machine = InPlaceSetSteps.Machine
        let witness = StepWitness<Machine, PlainSetSteps>(
            actions: InPlaceSetSteps.Action.allCases, plain: PlainSetSteps.init,
            expected: { $0.applying($1) }, successors: { try $0.successors(for: $1) }, send: { try $0.send($1) })
        // With the largest stride `insertSum` overflows, which traps in the author's method: those starts are not walked.
        try witness.check(from: Machine.initialMachines().filter { $0.state.stride != .max }, steps: 200)
        let commits = try inPlaceCommits(InPlaceSetSteps.self, in: fixtures)
        #expect(Set(commits.keys) == ["insert", "remove", "removePresent", "insertSum"])
        let model = try compiledFixture(InPlaceSetSteps.self, in: fixtures)
        let machine = try #require(try model.nativeMembers().compactMap { $0.as(StructDeclSyntax.self) }
            .first { $0.name.text == "Machine" })
        let methods = machine.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
        let dispatch = try #require(methods.first { $0.name.text == "_commitSelected" }).trimmedDescription
        for name in ["insert", "insertSum", "remove"] {
            let commit = try #require(commits[name])
            let ordinal = try #require(model.program.behavior.actions.first { $0.declaration.name == name }).id.ordinal
            let visit = try #require(methods.first { $0.name.text == "_visitSuccessors\(ordinal)" }).trimmedDescription
            #expect(commit.contains("SwiftTLA._nativeStageFieldMutation("), "\(name)")
            #expect(commit.contains("SwiftTLA._nativePublishFieldMutation("), "\(name)")
            #expect(!commit.contains("SwiftTLA._nativeFieldInsert("), "\(name)")
            #expect(!commit.contains("SwiftTLA._nativeFieldRemove("), "\(name)")
            #expect(!commit.contains("_nativeCaptureField(state, State._SwiftTLAField0.self)"), "\(name)")
            #expect(dispatch.contains("Self._step\(ordinal)(&_execution._state"), "\(name)")
            #expect(visit.contains("Self._step\(ordinal)(&_typedState"), "\(name)")
        }
        let removePresent = try #require(commits["removePresent"])
        #expect(removePresent.contains("SwiftTLA._nativeSetRemove(&"))
    }

    @Test("a key update on a dictionary without Int keys or values steps like plain Swift")
    func dictionarySteps() throws {
        typealias Machine = InPlaceDictionarySteps.Machine
        let witness = StepWitness<Machine, PlainDictionarySteps>(
            actions: InPlaceDictionarySteps.Action.allCases, plain: PlainDictionarySteps.init,
            expected: { $0.applying($1) }, successors: { try $0.successors(for: $1) }, send: { try $0.send($1) })
        try witness.check(from: Machine.initialMachines(), steps: 200)
        #expect(try Set(inPlaceCommits(InPlaceDictionarySteps.self, in: fixtures).keys) == ["mark", "markSum", "toggle", "probe"])
    }

    @Test("two collection writes in one step both change in place and step like plain Swift")
    func pairedSteps() throws {
        typealias Machine = InPlacePairedSteps.Machine
        let witness = StepWitness<Machine, PlainPairedSteps>(
            actions: InPlacePairedSteps.Action.allCases, plain: PlainPairedSteps.init,
            expected: { $0.applying($1) }, successors: { try $0.successors(for: $1) }, send: { try $0.send($1) })
        try witness.check(from: Machine.initialMachines(), steps: 300)
        let commits = try inPlaceCommits(InPlacePairedSteps.self, in: fixtures)
        #expect(Set(commits.keys) == ["record", "retire", "recordSum"])
        let record = try #require(commits["record"])
        #expect(record.contains("SwiftTLA._nativeSetInsert(&") && record.contains("SwiftTLA._nativeDictionaryReplaceInPlace(&"))
        let retire = try #require(commits["retire"])
        #expect(retire.contains("SwiftTLA._nativeSetRemove(&") && retire.contains("SwiftTLA._nativeSequenceAppendInPlace(&"))
    }

    @Test("a step with a payload changes its collection in place and steps like plain Swift")
    func payloadSteps() throws {
        typealias Machine = InPlacePayloadSteps.Machine
        let witness = StepWitness<Machine, PlainPayloadSteps>(
            actions: PlainPayloadSteps.actions, plain: PlainPayloadSteps.init,
            expected: { $0.applying($1) }, successors: { try $0.successors(for: $1) }, send: { try $0.send($1) })
        try witness.check(from: Machine.initialMachines(), steps: 200)
        #expect(try Set(inPlaceCommits(InPlacePayloadSteps.self, in: fixtures).keys) == ["put", "take", "tally", "putSum"])
    }

    @Test("an array element replacement or swap steps like plain Swift, and an index outside the array fails like a read")
    func arraySteps() throws {
        typealias Machine = InPlaceArraySteps.Machine
        let witness = StepWitness<Machine, PlainArraySteps>(
            actions: InPlaceArraySteps.Action.allCases, plain: PlainArraySteps.init,
            expected: { $0.applying($1) }, successors: { try $0.successors(for: $1) }, send: { try $0.send($1) })
        try witness.check(from: Machine.initialMachines(), steps: 400)

        // The witness above meets each failure. These fixed states name them.
        var machine = try #require(try Machine.initialMachines().first { $0.state.cursor == 0 && $0.state.stride == 1 })
        #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: 0, count: 3)) { try machine.send(.replace) }
        #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: 0, count: 3)) { try machine.send(.swap) }
        #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: 0, count: 3)) {
            _ = try machine.successors(for: .copyNext)
        }
        #expect(machine.state.row == [5, 3, 8])
        for _ in 0..<4 { try machine.send(.advance) }
        #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: 4, count: 3)) { try machine.send(.replace) }
        // The second index of a swap is checked after the first: the partner 2 is in range, 4 + 1 is not.
        #expect(throws: NativeMachineEvaluationError.indexOutOfBounds(index: 5, count: 3)) { try machine.send(.swapSum) }
        #expect(machine.state.row == [5, 3, 8])

        let commits = try inPlaceCommits(InPlaceArraySteps.self, in: fixtures)
        // `replaceOrSwap` writes under a condition, so its path is not `.inPlace` (its body still writes in place in each arm).
        #expect(Set(commits.keys) == ["replace", "replaceSum", "copyNext", "swap", "swapSum"])
        let replace = try #require(commits["replace"])
        #expect(replace.contains("SwiftTLA._nativeCheckSequenceIndex(") && !replace.contains("sequenceReplacing"))
        let swap = try #require(commits["swap"])
        #expect(swap.contains("SwiftTLA._nativeSequenceSwapInPlace(&") && !swap.contains("sequenceSwapping"))
    }
}
