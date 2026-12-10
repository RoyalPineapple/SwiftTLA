import Testing
import SwiftSyntax
import SwiftTLACompilerSupport
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

/// What plain Swift says one action does to one state.
private enum ExpectedStep<Plain: Equatable> {
    case next(Plain)
    case disabled
    case failure(NativeMachineEvaluationError)
}

/// Walks a generated machine and requires `send` and `successors(for:)` to agree with a
/// hand-written transition function at every visited state, for every action.
private struct StepWitness<Machine: GeneratedModelMachine, Plain: Equatable> {
    let actions: [Machine.Action]
    /// Must build new collections, so a write through a shared buffer cannot change the copy too.
    let plain: (Machine.State) -> Plain
    let expected: (Plain, Machine.Action) -> ExpectedStep<Plain>
    let successors: (Machine, Machine.Action) throws -> [Machine]
    let send: (inout Machine, Machine.Action) throws -> Void

    func check(from initial: [Machine], steps: Int) throws {
        #expect(initial.count > 1)
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        var visited = 0
        for start in initial {
            var walker = start
            for _ in 0..<steps {
                let before = plain(walker.state)
                var enabled: [(action: Machine.Action, after: Plain)] = []
                for action in actions {
                    let outcome = expected(before, action)
                    try compare(walker, action, outcome)
                    if case .next(let after) = outcome { enabled.append((action, after)) }
                }
                // Every other holder is gone here, so this `send` owns the collection buffers.
                #expect(plain(walker.state) == before)
                visited += 1
                guard !enabled.isEmpty else { break }
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let choice = enabled[Int((seed >> 33) % UInt64(enabled.count))]
                try send(&walker, choice.action)
                #expect(plain(walker.state) == choice.after)
            }
        }
        #expect(visited > initial.count)
    }

    private func compare(_ machine: Machine, _ action: Machine.Action, _ outcome: ExpectedStep<Plain>) throws {
        let prior = machine.snapshot
        var sent = machine
        switch outcome {
        case .next(let after):
            let reported = try successors(machine, action)
            #expect(reported.count == 1)
            #expect(reported.first.map { plain($0.state) } == after)
            try send(&sent, action)
            #expect(plain(sent.state) == after)
            #expect(reported.first?.snapshot == sent.snapshot)
        case .disabled:
            #expect(try successors(machine, action).isEmpty)
            #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try send(&sent, action) }
            #expect(sent.snapshot == prior)
        case .failure(let reason):
            #expect(throws: reason) { _ = try successors(machine, action) }
            #expect(throws: reason) { try send(&sent, action) }
            #expect(sent.snapshot == prior)
        }
        // The copy that was sent must not have written through to the machine it was copied from.
        #expect(machine.snapshot == prior)
    }
}

/// Checked addition, as the generated machine reports it.
private func sum(_ left: Int, _ right: Int) -> Result<Int, NativeMachineEvaluationError> {
    let result = left.addingReportingOverflow(right)
    return result.overflow ? .failure(.integerOverflow(.addition, operands: [left, right])) : .success(result.partialValue)
}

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
            switch sum(cursor, stride) {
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
            switch sum(cursor, stride) {
            case .success(let total): next.flags[cursor > 1] = total
            case .failure(let reason): return .failure(reason)
            }
        case .toggle:
            if rows[cursor] != nil { next.rows[cursor] = cursor > 0 }
        case .probe:
            switch sum(cursor, stride) {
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
            switch sum(cursor, stride) {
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
            switch sum(stride, value) {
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
                let value = try sum(cursor, stride).get()
                next.row[try position(cursor).get()] = value
            case .copyNext:
                let value = row[try position(cursor + 1).get()]
                next.row[try position(cursor).get()] = value
            case .swap:
                let first = try position(cursor).get()
                next.row.swapAt(first, try position(partner).get())
            case .swapSum:
                let second = try sum(cursor, stride).get()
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

/// The generated commit of each action whose collection writes change the collection in place, by action name.
private func inPlaceCommits<Model>(_ model: Model.Type) throws -> [String: String] {
    let compilation = try syntaxSpecification(model, in: "InPlaceCollectionStepFixtures.swift")
    let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
    var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: String(describing: model), program: program))
    var functions: [String: String] = [:]
    for member in try emitter.machineMembers() {
        if let function = member.as(FunctionDeclSyntax.self) { functions[function.name.text] = function.description }
    }
    var commits: [String: String] = [:]
    for action in program.behavior.actions {
        guard case .inPlace = emitter.stepPath(for: action) else { continue }
        if let commit = functions["_commit\(action.id.ordinal)"] {
            commits[program.layout.actions[action.id.ordinal].declaration.name] = commit
        }
    }
    return commits
}

struct InPlaceCollectionStepTests {
    @Test("a one-member set insert or remove steps like plain Swift, through send and through successors")
    func setSteps() throws {
        typealias Machine = InPlaceSetSteps.Machine
        let witness = StepWitness<Machine, PlainSetSteps>(
            actions: InPlaceSetSteps.Action.allCases, plain: PlainSetSteps.init,
            expected: { $0.applying($1) }, successors: { try $0.successors(for: $1) }, send: { try $0.send($1) })
        try witness.check(from: Machine.initialMachines(), steps: 200)
        #expect(try Set(inPlaceCommits(InPlaceSetSteps.self).keys) == ["insert", "remove", "removePresent", "insertSum"])
    }

    @Test("a key update on a dictionary without Int keys or values steps like plain Swift")
    func dictionarySteps() throws {
        typealias Machine = InPlaceDictionarySteps.Machine
        let witness = StepWitness<Machine, PlainDictionarySteps>(
            actions: InPlaceDictionarySteps.Action.allCases, plain: PlainDictionarySteps.init,
            expected: { $0.applying($1) }, successors: { try $0.successors(for: $1) }, send: { try $0.send($1) })
        try witness.check(from: Machine.initialMachines(), steps: 200)
        #expect(try Set(inPlaceCommits(InPlaceDictionarySteps.self).keys) == ["mark", "markSum", "toggle", "probe"])
    }

    @Test("two collection writes in one step both change in place and step like plain Swift")
    func pairedSteps() throws {
        typealias Machine = InPlacePairedSteps.Machine
        let witness = StepWitness<Machine, PlainPairedSteps>(
            actions: InPlacePairedSteps.Action.allCases, plain: PlainPairedSteps.init,
            expected: { $0.applying($1) }, successors: { try $0.successors(for: $1) }, send: { try $0.send($1) })
        try witness.check(from: Machine.initialMachines(), steps: 300)
        let commits = try inPlaceCommits(InPlacePairedSteps.self)
        #expect(Set(commits.keys) == ["record", "retire", "recordSum"])
        let record = try #require(commits["record"])
        #expect(record.contains(".insert(") && record.contains(".index(forKey:"))
        let retire = try #require(commits["retire"])
        #expect(retire.contains(".remove(") && retire.contains(".append("))
    }

    @Test("a step with a payload changes its collection in place and steps like plain Swift")
    func payloadSteps() throws {
        typealias Machine = InPlacePayloadSteps.Machine
        let witness = StepWitness<Machine, PlainPayloadSteps>(
            actions: PlainPayloadSteps.actions, plain: PlainPayloadSteps.init,
            expected: { $0.applying($1) }, successors: { try $0.successors(for: $1) }, send: { try $0.send($1) })
        try witness.check(from: Machine.initialMachines(), steps: 200)
        #expect(try Set(inPlaceCommits(InPlacePayloadSteps.self).keys) == ["put", "take", "tally", "putSum"])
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

        let commits = try inPlaceCommits(InPlaceArraySteps.self)
        // `replaceOrSwap` writes under a condition, so it assigns a whole new array and has no in-place commit.
        #expect(Set(commits.keys) == ["replace", "replaceSum", "copyNext", "swap", "swapSum"])
        let replace = try #require(commits["replace"])
        #expect(replace.contains("checkSequenceIndex(") && !replace.contains("sequenceReplacing"))
        let swap = try #require(commits["swap"])
        #expect(swap.contains(".swapAt(") && !swap.contains("sequenceSwapping"))
    }
}
