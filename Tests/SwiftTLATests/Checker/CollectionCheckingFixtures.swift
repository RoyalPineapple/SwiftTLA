import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SetStepMachine {
    private(set) var seen: Set<Int> = []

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
    private(set) var values: [Int] = []

    @Action("append") mutating func append() throws {
        try require(values.count < 2)
        values.append(1)
    }

    @Invariant("bounded") var bounded: Bool { values.count <= 2 }
}

@TLAModel
struct SequenceConcatenationMachine {
    private(set) var front: [Int] = [1]
    private(set) var back: [Int] = [2, 2]

    @Action("combine") mutating func combine() throws {
        try require(front.count == 1)
        front = front + back
    }

    @Invariant("bounded") var bounded: Bool { front.count <= 3 && back.count == 2 }
}

@TLAModel
struct FallibleSequenceConcatenationMachine {
    private(set) var front: [Int] = [1]
    private(set) var back: [Int] = [2, 2]
    private(set) var frontLength: Int = anyOf(1...2)
    private(set) var backLength: Int = anyOf(2...3)

    @Action("combine") mutating func combine() {
        front = front.prefix(length: frontLength) + back.prefix(length: backLength)
    }
}

/// The prefix of `values` through `length`, then 3. A length beyond the array is invalid: only length 1 runs.
@TLAModel
struct FallibleSequenceAppendMachine {
    private(set) var values: [Int] = [1]
    private(set) var length: Int = anyOf(1...2)

    @Action("append") mutating func append() {
        values = values.prefix(length: length)
        values.append(3)
    }
}

@TLAModel
struct FallibleSequenceLengthMachine {
    private(set) var values: [Int] = [1]
    private(set) var length: Int = anyOf(1...2)
    private(set) var result: Int = 0

    @Action("measure") mutating func measure() {
        result = values.prefix(length: length).count
    }
}

/// The first entry of the prefix of `values` through `length`. Length 0 has no first entry and length 2 exceeds the
/// array, so only length 1 runs.
@TLAModel
struct FallibleSequenceHeadMachine {
    private(set) var values: [Int] = [1]
    private(set) var length: Int = anyOf(0...2)
    private(set) var result: Int = 0

    static func firstEntry(_ entries: [Int]) -> Int {
        entries[0]
    }

    @Action("readHead") mutating func readHead() {
        result = Self.firstEntry(values.prefix(length: length))
    }
}

@TLAModel
struct FiniteInitialStepMachine {
    private(set) var phase: Int = anyOf(Set<Int>([1, 2]))

    @Action("prepare") mutating func prepare() throws {
        try require(phase == 1)
        phase = 2
    }

    @Invariant("knownPhase") var knownPhase: Bool { phase == 1 || phase == 2 }
}
