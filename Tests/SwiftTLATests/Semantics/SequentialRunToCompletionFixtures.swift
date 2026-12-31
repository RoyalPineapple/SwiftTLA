import SwiftTLA
import SwiftTLAMacros

/// The append runs first, then the arm may replace the whole array; the read after the arm reaches past the start of
/// a one-element input.
@TLAModel
struct ConditionalCapturedCollection {
    package let input: [Int]

    private(set) var items: [Int] = [1]
    private(set) var observed = 0

    @Action mutating func advance() {
        items.append(4)
        if input.count == 2 {
            items = input
        }
        observed = input[input.count - 2]
    }
}

/// Sums the configured input one element at a step, then appends the total to a log.
@TLAModel
struct SequentialInputSum {
    package let input: [Int]

    private(set) var pending: [Int]
    private(set) var total = 0
    private(set) var log: [Int] = []

    init(input: [Int]) {
        self.input = input
        pending = input
    }

    @TLAName("sum") @Process
    private static func run() async throws {
        while try await add() {}
        try await record()
    }

    @Step private mutating func add() -> Bool {
        if pending.isEmpty {
            return false
        } else {
            total += pending[0]
            pending = Array(pending.dropFirst())
            return true
        }
    }

    @Step private mutating func record() { log.append(total) }
}

/// Doubles `value` three times. The larger start overflows on the second doubling.
@TLAModel
struct SequentialDoubling {
    private(set) var value: Int = #anyOf(Set([1, 2_305_843_009_213_693_952]))
    private(set) var rounds = 0

    @TLAName("doubling") @Process
    private static func run() async throws {
        while try await grow() {}
    }

    @Step private mutating func grow() -> Bool {
        if rounds < 3 {
            value += value
            rounds += 1
            return true
        } else {
            return false
        }
    }
}

/// The second step has two arms, and both can run.
@TLAModel
struct SequentialTwoArmStep {
    private(set) var value = 0

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await prepare()
        try await fork()
    }

    @Step private mutating func prepare() { value = 1 }

    @Step private mutating func fork() throws {
        if try #oneOf([true, false]) {
            value = 2
        } else {
            value = 3
        }
    }
}

/// The second step chooses one of two members.
@TLAModel
struct SequentialTwoMemberChoice {
    private(set) var value = 0

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await prepare()
        try await pick()
    }

    @Step private mutating func prepare() { value = 1 }

    @Step private mutating func pick() throws {
        let selected = try #oneOf(2...3)
        value = selected
    }
}

/// The second step writes, then chooses: the run takes it on a copy of the state, through `step`.
@TLAModel
struct SequentialPickAfterWrite {
    private(set) var value = 0
    private(set) var rounds = 0

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await prepare()
        try await pick()
    }

    @Step private mutating func prepare() { value = 1 }

    @Step private mutating func pick() throws {
        rounds += 1
        value = try #oneOf(2...3)
    }
}

/// The second step waits for a value the first step never writes.
@TLAModel
struct SequentialBlockedStep {
    private(set) var value = 0

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await prepare()
        try await wait()
    }

    @Step private mutating func prepare() { value = 1 }

    @Step private mutating func wait() throws {
        try #when(value > 1)
        value = 0
    }
}

/// Each step reads one script entry and changes a collection in one arm of a condition. An entry past the
/// end of `items` traps in its arm, and a large entry overflows `total` after the arms.
@Fair @TLAModel
struct ConditionalCollectionWrites {
    let script: [Int]

    private(set) var items: [Int] = [5, 6, 7]
    private(set) var seen: Set<Int> = []
    private(set) var counts: [Int: Int] = [:]
    private(set) var cursor = 0
    private(set) var total = 0

    @TLAName("ConditionalCollectionWrites") @Process
    private static func run() async throws {
        while try await apply() {}
    }

    @Step private mutating func apply() -> Bool {
        if cursor < script.count {
            cursor += 1
            let entry = script[cursor - 1]
            if entry > 10 {
                items[entry - 11] = total
                seen.insert(entry)
            } else if entry > 5 {
                items.swapAt(entry - 6, items.count - 1)
                counts[entry] = items[0]
            } else if entry > 0 {
                items.append(total)
                seen.remove(entry + 10)
            } else {
                // The whole value, in the arm beside the element writes of the same variable.
                items = items + [total, cursor]
            }
            total += entry
            return true
        } else {
            return false
        }
    }
}

/// `pick` has two arms, of which one can run, so the run sends it. The steps around it append to and
/// write `items` in its own buffer, before and after the machine's state takes the run's locals.
@TLAModel
struct SequentialSendBetweenInlineSteps {
    private(set) var items: [Int] = []
    private(set) var rounds = 0

    @TLAName("SequentialSendBetweenInlineSteps") @Process
    private static func run() async throws {
        while try await grow() {
            try await pick()
            try await mark()
        }
        try await finish()
    }

    @Step private mutating func grow() -> Bool {
        if rounds < 4 {
            items.append(rounds)
            return true
        } else {
            return false
        }
    }

    @Step private mutating func pick() throws {
        let arm = try #oneOf(1...2)
        if arm == 1 {
            try #when(rounds % 2 == 0)
            items.append(10)
        } else {
            try #when(rounds % 2 == 1)
            items = items + [20]
        }
    }

    @Step private mutating func mark() {
        items[0] = rounds
        rounds += 1
    }

    @Step private func finish() {}
}

/// Writes one element of an array at each step. A run that takes the step on the state it holds writes the element in
/// the array's own buffer, so the buffer the start allocated stays the one the state holds.
@TLAModel
struct SequentialElementWrites {
    let size: Int

    private(set) var items: [Int]
    private(set) var cursor = 0

    init(size: Int) {
        self.size = size
        items = Array(repeating: 0, count: size)
    }

    @TLAName("writes") @Process
    private static func run() async throws {
        while try await write() {}
    }

    @Step private mutating func write() -> Bool {
        if cursor < size {
            items[cursor] = cursor + 1
            cursor += 1
            return true
        } else {
            return false
        }
    }
}

/// The second step writes, then refuses. None of its writes may land: the run keeps the state before it.
@TLAModel
struct SequentialLateRefusal {
    private(set) var items: [Int] = []
    private(set) var value = 0

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await prepare()
        try await stall()
    }

    @Step private mutating func prepare() {
        items.append(1)
        value = 1
    }

    @Step private mutating func stall() throws {
        try #when(value > 2)
        items.append(2)
        value = 2
    }
}

@TLAModel
struct SequentialRenamedSteps {
    private(set) var value = 0

    @Process private static func run() async throws {
        try await prime()
        try await publish()
        try await seal()
    }

    @TLAName("SeedValue") @Step private mutating func prime() { value = 2 }

    @TLAName("DeliverValue") @Step private mutating func publish() throws {
        try #when(value + 3 == 5)
        value += 3
    }

    @TLAName("CloseValue") @Step private mutating func seal() { value += 5 }
}
