import Testing
import SwiftSyntax
import SwiftTLACompilerSupport
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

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

struct InPlaceCollectionStepTests {
    private let fixtures = "InPlaceCollectionStepFixtures.swift"

    @Test("a one-member set insert or remove steps like plain Swift, through send and through successors")
    func setSteps() throws {
        typealias Machine = InPlaceSetSteps.Machine
        let witness = StepWitness<Machine, PlainSetSteps>(
            actions: InPlaceSetSteps.Action.allCases, plain: PlainSetSteps.init,
            expected: { $0.applying($1) }, successors: { try $0.successors(for: $1) }, send: { try $0.send($1) })
        try witness.check(from: Machine.initialMachines(), steps: 200)
        #expect(try Set(inPlaceCommits(InPlaceSetSteps.self, in: fixtures).keys) == ["insert", "remove", "removePresent", "insertSum"])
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
        #expect(try Set(inPlaceCommits(InPlacePayloadSteps.self, in: fixtures).keys) == ["put", "take", "tally", "putSum"])
    }
}
