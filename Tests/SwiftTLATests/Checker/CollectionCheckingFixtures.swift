import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SetStepMachine {
    var seen: Set<Int> = []

    @Action("add") mutating func add() {
        seen.insert(1)
    }

    @Action("remove") mutating func remove() throws {
        try require(seen.contains(1))
        seen.remove(1)
    }

    @Invariant("bounded") var bounded: Bool { seen.isEmpty || seen.contains(1) }
}

@TLAModel
struct ArrayStepMachine {
    var values: [Int] = []

    @Action("append") mutating func append() throws {
        try require(values.count < 2)
        values.append(1)
    }

    @Invariant("bounded") var bounded: Bool { values.count <= 2 }
}

@TLAModel
struct SequenceConcatenationMachine {
    var front: [Int] = [1]
    var back: [Int] = [2, 2]

    @Action("combine") mutating func combine() throws {
        try require(front.count == 1)
        front = front + back
    }

    @Invariant("bounded") var bounded: Bool { front.count <= 3 && back.count == 2 }
}

@TLAModel
struct FallibleSequenceConcatenationMachine {
    var front: [Int] = [1]
    var back: [Int] = [2, 2]
    var frontLength: Int = anyOf(1...2)
    var backLength: Int = anyOf(2...3)

    @Action("combine") mutating func combine() {
        front = front.prefix(length: frontLength) + back.prefix(length: backLength)
    }
}

@TLAModel(.fixture)
enum FallibleSequenceAppendMachine {
    @_FixtureState struct State {
        var values: [Int]
        var length: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case append
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FallibleSequenceAppendMachine") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                values: .value([Int]([1])),
                length: .oneOf(IntRange(1, through: 2)))

            Do(Action.append) {
                Assign(state.values, to: state.values.prefix(length: state.length).appending(3))
            }
        }
    }
}

@TLAModel
struct FallibleSequenceLengthMachine {
    var values: [Int] = [1]
    var length: Int = anyOf(1...2)
    var result: Int = 0

    @Action("measure") mutating func measure() {
        result = values.prefix(length: length).count
    }
}

@TLAModel(.fixture)
enum FallibleSequenceHeadMachine {
    @_FixtureState struct State {
        var values: [Int]
        var length: Int
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case readHead
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FallibleSequenceHeadMachine") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                values: .value([Int]([1])),
                length: .oneOf(IntRange(0, through: 2)))

            Do(Action.readHead) {
                Assign(state.result, to: state.values.prefix(length: state.length).head())
            }
        }
    }
}

@TLAModel
struct FiniteInitialStepMachine {
    var phase: Int = anyOf(Set<Int>([1, 2]))

    @Action("prepare") mutating func prepare() throws {
        try require(phase == 1)
        phase = 2
    }

    @Invariant("knownPhase") var knownPhase: Bool { phase == 1 || phase == 2 }
}

@TLAModel
struct OrderedCollectionCommitFailure {
    @TLADomain(IntRange(0, through: 1)) package let start: Int

    var queue: [Int] = [3, 5]
    var entries: [Int: Int] = [0: 11, 1: 13]
    var divisor: Int
    var number: Int = Int.max

    init(start: Int) {
        self.start = start
        divisor = start
    }

    @Action("advance") mutating func advance() {
        queue.append(1)
        divisor = 1 / divisor
        number += 1
    }

    @Action("replace") mutating func replace() {
        entries[0] = 99
        divisor = 1 / divisor
        number += 1
    }
}
