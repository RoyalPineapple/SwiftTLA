import Testing
import SwiftParser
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
        try witness.check(from: Machine.initialMachines(), steps: 200)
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

    @Test("A set write before a failed key update records the changed set without a local buffer")
    func setWritePrecedingFailedUpdate() throws {
        let body = try #require(try inPlaceCommits(InPlacePairedSteps.self, in: fixtures)["recordSum"])
        #expect(!body.contains("_historyValue"))

        let entry = try #require(try InPlacePairedSteps.Machine.initialMachines().first {
            $0.state.cursor == 0 && $0.state.stride == 1
        })
        var context = CheckingContext(registers: try entry.initialCheckingRegisters())
        context.startRecordingActionFailureHistory()
        _ = try entry.visitValidationOutcomes(checking: &context) { _, _ in true } onEvaluationFailure: { _, _ in true }
        let events = context.finishRecordingActionFailureHistory()
        try #require(events.count == 1)
        #expect(events[0].reason == .divisionByZero && events[0].target == 1)
        #expect(events[0].before.map(\.target) == [0])
        #expect(events[0].before.map(\.value) == [.set([.int(1)])])
        #expect(entry.state.members.isEmpty)
    }

    @Test("A removal, a key update, a key insert, a key removal and a swap are recorded with the values they leave",
          arguments: [1, 3])
    func writesPrecedingFailedDivision(cursor: Int) throws {
        #expect(try Set(inPlaceCommits(InPlaceWriteHistory.self, in: fixtures).keys) == ["update"])
        let entry = try #require(try InPlaceWriteHistory.Machine.initialMachines().first { $0.state.cursor == cursor })
        var context = CheckingContext(registers: try entry.initialCheckingRegisters())
        context.startRecordingActionFailureHistory()
        _ = try entry.visitValidationOutcomes(checking: &context) { _, _ in true } onEvaluationFailure: { _, _ in true }
        let events = context.finishRecordingActionFailureHistory()
        try #require(events.count == 1)
        #expect(events[0].reason == .divisionByZero && events[0].target == 7)

        // Only an insert adds an absent key. An update or a removal of one changes nothing.
        let present: [TLAValue] = [
            .set([.int(5)]),
            .function([.int(1): .int(21), .int(5): .int(50)]),
            .function([.int(1): .int(31), .int(5): .int(50)]),
            .function([.int(5): .int(50)]),
            .tuple([.int(3), .int(5), .int(8)])
        ]
        let absent: [TLAValue] = [
            .set([.int(1), .int(5)]),
            .function([.int(1): .int(10), .int(5): .int(50)]),
            .function([.int(1): .int(10), .int(3): .int(33), .int(5): .int(50)]),
            .function([.int(1): .int(10), .int(5): .int(50)]),
            .tuple([.int(5), .int(8), .int(3)])
        ]
        #expect(events[0].before.map(\.target) == [0, 1, 2, 3, 4])
        #expect(events[0].before.map(\.value) == (cursor == 1 ? present : absent))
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

    @Test("Sequence snapshots are formed inside the history recorder")
    func lazySequenceWriteProjection() throws {
        let body = try #require(try inPlaceCommits(InPlaceSequenceHistory.self, in: fixtures)["update"])
        let calls = IdentityStepSites(viewMode: .sourceAccurate)
        calls.walk(SwiftParser.Parser.parse(source: body))
        let projections = calls.calls["_nativeRecordReachedWrite", default: []].compactMap { call in
            call.arguments.first { $0.label?.text == "value" }?.expression.trimmedDescription
        }
        #expect(projections.contains { $0.contains("SwiftTLA._nativeSequenceAppend(") })
        #expect(projections.contains { $0.contains("SwiftTLA._nativeSequenceReplacing(") })
        #expect(!body.contains("_historyValue"))
    }

    @Test("A failed sequence write preserves its exact prefix and leaves the shared snapshot intact", arguments: [0, 2, 4])
    func failedSequenceWrites(cursor: Int) throws {
        let entry = try #require(try InPlaceSequenceHistory.Machine.initialMachines().first {
            $0.state.cursor == cursor && $0.state.divisor == 0
        })
        let before = entry.snapshot
        let valid = cursor == 2
        let reason: NativeMachineEvaluationError = valid ? .divisionByZero : .indexOutOfBounds(index: cursor, count: 3)
        var context = CheckingContext(registers: try entry.initialCheckingRegisters())
        context.startRecordingActionFailureHistory()
        var errors: [NativeMachineEvaluationError] = []
        _ = try entry.visitValidationOutcomes(checking: &context) { _, _ in
            Issue.record("A failed write yielded a successor")
            return true
        } onEvaluationFailure: { _, error in
            errors.append(error)
            return true
        }
        #expect(errors == [reason])
        let events = context.finishRecordingActionFailureHistory()
        try #require(events.count == 1)
        let event = try #require(events.first)
        var expected: [TLAValue] = [.tuple([.int(5), .int(3), .int(8), .int(0)])]
        if valid { expected.append(.tuple([.int(5), .int(20), .int(8)])) }
        #expect(event.reason == reason)
        #expect(event.before.map(\.target) == (valid ? [0, 1] : [0]))
        #expect(event.before.map(\.value) == expected)

        var live = entry
        #expect(throws: reason) { try live.send(.update) }
        #expect(live.snapshot == before)
        #expect(before.state.log == [5, 3, 8] && before.state.row == [5, 3, 8])
    }

    @Test("Successive sequence writes advance the live buffers and preserve older snapshots")
    func successiveSequenceWrites() throws {
        var live = try #require(try InPlaceSequenceHistory.Machine.initialMachines().first {
            $0.state.cursor == 2 && $0.state.divisor == 1
        })
        let before = live.snapshot
        var context = CheckingContext(registers: try live.initialCheckingRegisters())
        var successors: [InPlaceSequenceHistory.Machine.Snapshot] = []
        _ = try live.visitValidationOutcomes(checking: &context) { _, next in
            successors.append(next.snapshot)
            return true
        } onEvaluationFailure: { _, reason in
            Issue.record("Unexpected evaluation failure: \(reason)")
            return true
        }
        try live.send(.update)
        let first = live.snapshot
        try live.send(.update)
        #expect(successors == [first])
        #expect(live.state.log == [5, 3, 8, 0, 10] && live.state.row == [5, 30, 8] && live.state.result == 20)
        #expect(first.state.log == [5, 3, 8, 0] && first.state.row == [5, 20, 8] && first.state.result == 10)
        #expect(before.state.log == [5, 3, 8] && before.state.row == [5, 3, 8] && before.state.result == 0)
    }
}
