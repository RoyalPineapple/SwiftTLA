import SwiftTLA
import SwiftTLAMacros

// A system schedules the turns as the process awaits them, regardless of declaration order.
@TLAModel struct CheckedStepOrder {
    private(set) var value = 0

    @Process private static func run() async throws {
        try await first(add: 1)
        try await second()
    }

    @Step private mutating func second() { value += 1 }
    @Step private mutating func first(add amount: Int) { value += amount }
}

@TLAModel struct CheckedLoopCall {
    private(set) var value = 0

    @Process private static func run() async throws {
        while try await ready() { try await work(7) }
        try await finish()
    }

    @Step private func ready() -> Bool { value == 0 }
    @TLAName("Work") private mutating func work(_ amount: Int) async { await add(amount) }
    @Step private mutating func add(_ amount: Int) { value += amount }
    @Step private func finish() {}
}

@TLAModel struct CheckedBooleanFamily {
    private(set) var order: [Bool] = []

    @Process private static func run(_ member: Bool) async throws {
        try await record(member)
    }

    @Step private mutating func record(_ member: Bool) { order.append(member) }
}

// The last step of an iteration moves straight to the next value or out of the loop.
@TLAModel struct CheckedRounds {
    static let rounds = 2
    private(set) var values: [Int] = []

    @Process private static func run() async throws {
        for round in 1...Self.rounds {
            for index in 0..<3 {
                try await append(round, index)
                if try await stop(index) { break }
            }
        }
        for unused in 3..<3 {
            try await unreachable(unused)
        }
    }

    @Step private mutating func append(_ round: Int, _ index: Int) { values.append(round * 10 + index) }
    @Step private mutating func stop(_ index: Int) -> Bool { index == 1 }
    @Step private mutating func unreachable(_ unused: Int) { values.append(unused) }

    @Temporal var ordered: TemporalProperty { .eventually(values == [10, 11, 20, 21]) }
}

// Take one optional value, then require a second. Each copy follows a different path.
@TLAModel struct CheckedSelection {
    static let people: Set<Int> = Set(0...2)
    private(set) var seen: [Int: Int] = [:]

    @Process private static func run(@In(people) id: Int) async throws {
        if let first = try await request(id) {
            guard let second = try await confirm(first) else { return }
            try await record(id, second)
        } else {
            try await skip(id)
        }
    }

    private func request(_ who: Int) async throws -> Int? {
        try await begin(who)
        return try await read(who)
    }

    @Step private mutating func begin(_ id: Int) { seen[id] = 0 }
    @Step private mutating func read(_ id: Int) -> Int? {
        guard id > 0 else { return nil }
        return id
    }
    @Step private mutating func confirm(_ value: Int) -> Progress<Int?> {
        guard value == 2 else { return .completed(nil) }
        return .completed(value + 1)
    }
    @Step private mutating func record(_ id: Int, _ value: Int) { seen[id] = value }
    @Step private mutating func skip(_ id: Int) { seen[id] = -1 }

    @Temporal var eachPath: TemporalProperty { .eventually(seen == [0: -1, 1: 0, 2: 3]) }
}

// Both return sites fill the same binding. Only one runs in each copy.
@TLAModel struct CheckedAlternatives {
    static let people = Set(0...1)
    private(set) var totals: [Int: Int] = [:]

    @Process private static func run(@In(people) id: Int) async throws {
        let amount = try await request(id)
        try await record(id, amount)
    }

    private func request(_ id: Int) async throws -> Int {
        if try await first(id) { return try await small() }
        return try await large()
    }

    @Step private mutating func first(_ id: Int) -> Bool { id == 0 }
    @Step private mutating func small() -> Int { 2 }
    @Step private mutating func large() -> Int { 5 }
    @Step private mutating func record(_ id: Int, _ amount: Int) { totals[id] = amount }

    @Temporal var eachPath: TemporalProperty { .eventually(totals == [0: 2, 1: 5]) }
}

@TLAModel struct CheckedInterference {
    private(set) var value = 2
    private(set) var observed = 0

    @Process private static func run() async throws {
        let saved = try await read()
        try await consume(saved)
    }
    @Step private func read() -> Int { value }
    @Step private mutating func consume(_ saved: Int) { observed = saved }
    @Action mutating func clear() { value = 0 }
}

@TLAModel struct CheckedEmptyRange {
    private(set) var value = 0

    @Process private static func run() async throws {
        for unused in 3..<3 { try await unreachable(unused) }
    }
    @Step private mutating func unreachable(_ input: Int) { value = input }
}

// The first result must remain available when a peer writes the same source entry.
@TLAModel struct CheckedSharedSource {
    static let people = Set(1...2)
    private(set) var count = 0
    private(set) var total = 0
    private(set) var saved: [Int: Int] = [1: 0, 2: 0]

    @Process private static func run(@In(people) id: Int) async throws {
        let contribution = try await reserve(id)
        try await record(id, value: contribution)
    }

    @Step private mutating func reserve(_ id: Int) -> Progress<Int> {
        count += 1
        saved[1] = count
        return .completed(saved[id]!)
    }

    @Step private mutating func record(_ id: Int, value: Int) { total += value }
}

// Unlike a decision used only for control, this result is read again after a write.
@TLAModel struct CheckedKeptDecision {
    private(set) var flag = true
    private(set) var seen: [Bool] = []

    @Process private static func run() async throws {
        while let left = try await choose() {
            if left { try await clear() } else { try await set() }
            try await record(left)
        }
    }

    @Step private func choose() -> Bool? {
        guard seen.count < 2 else { return nil }
        return .some(flag)
    }
    @Step private mutating func clear() { flag = false }
    @Step private mutating func set() { flag = true }
    @Step private mutating func record(_ left: Bool) { seen.append(left) }
}

@TLAModel struct CheckedFamilyRounds {
    static let people = Set(0...1)
    static let rounds = 2
    private(set) var totals: [Int: Int] = [0: 0, 1: 0]

    @Process private static func run(@In(people) id: Int) async throws {
        for round in 1...Self.rounds {
            try await add(id, round)
        }
    }

    @Step private mutating func add(_ id: Int, _ round: Int) throws {
        try #when(round > 0)
        totals[id] = totals[id]! + round
    }
}

// A procedure: an `async` method made of steps, awaited by the process like one of them.
@TLAModel struct CheckedHandshake {
    static let sides: Set<Int> = Set(0...1)
    private(set) var greeted: Set<Int> = []
    private(set) var done: Set<Int> = []

    @Process private static func side(@In(sides) id: Int) async throws {
        try await greet(id)
        try await finish(id)
    }

    private func greet(_ me: Int) async throws {
        try await wave(me)
        try await waitForOther(me)
    }

    @Step private mutating func wave(_ me: Int) {
        greeted.insert(me)
    }

    @Step private mutating func waitForOther(_ me: Int) -> Progress<Void> {
        guard greeted.count == 2 else { return .pending }
        return .completed()
    }

    @Step private mutating func finish(_ id: Int) {
        done.insert(id)
    }

    @Invariant var doneOnlyAfterBothGreet: Bool { done.isEmpty || greeted.count == 2 }
    @Temporal var bothFinish: TemporalProperty { .eventually(done.count == 2) }
}

@TLAModel struct CheckedFramedRead {
    private(set) var value = 2
    private(set) var observed = 0

    @Process private static func run() async throws {
        let saved = try await sample()
        try await replace(9)
        try await record(saved)
    }

    private mutating func replace(_ replacement: Int) async { await write(replacement) }
    @Step private func sample() -> Int { value }
    @Step private mutating func write(_ replacement: Int) { value = replacement }
    @Step private mutating func record(_ saved: Int) { observed = saved }
}

@TLAModel struct CheckedOwnEntry {
    static let people = Set(1...2)
    private(set) var reserved: TotalMap<Int, Int> = TotalMap(keys: 1...2, repeating: 0)
    private(set) var observed: [Int] = []

    @Process private static func run(@In(people) id: Int) async throws {
        let contribution = try await reserve(id)
        try await record(contribution)
    }

    @Step private mutating func reserve(_ id: Int) -> Int {
        reserved[id] = id + 3
        return reserved[id]
    }

    @Step private mutating func record(_ value: Int) { observed.append(value) }
}

@TLAModel struct CheckedFrameArguments {
    private(set) var received = ""

    @Process private static func run() async throws {
        try await begin()
        try await receive("ready", true)
        try await finish()
    }

    private mutating func receive(_ text: String, _ include: Bool) async { await write(text, include) }

    @Step private func begin() {}
    @Step private mutating func write(_ text: String, _ include: Bool) { if include { received = text } }
    @Step private func finish() {}
}

@TLAModel struct CheckedLookupArgument {
    static let people = Set(1...2)
    private(set) var totals: [Int: Int] = [:]
    private(set) var values = [1: 11, 2: 22]

    @Process private static func run(@In(people) id: Int) async throws {
        let saved = try await sample()
        try await record(id, saved[1]!)
    }

    @Step private func sample() -> [Int: Int] { values }
    @Step private mutating func record(_ id: Int, _ value: Int) { totals[id] = value }
}

@TLAModel struct CheckedProgressLoop {
    private(set) var value = 0

    @Process private static func run() async throws {
        while true { try await advance() }
    }

    @Step private mutating func advance() throws -> Progress<Void> {
        try #when(value < 2)
        value += 1
        return .pending
    }
}

@TLAModel struct CheckedEarlyExit {
    private(set) var count: Int = #anyOf(0...1)

    @TLAName("Count") @Process
    private static func countOnce() async throws { try await increment() }

    @Step private mutating func increment() -> Progress<Void> {
        if count == 0 { return .pending }
        count += 1
        return .completed()
    }
}

@TLAModel struct CheckedInputLabels {
    private(set) var total = 0

    @Action mutating func set(@SwiftTLA.In(1...2) to value: Int) { total = value }

    @Process private static func run(@SwiftTLA.In(1...2) id: Int) async throws {
        let amount = try await sample(id)
        try await put(7, plus: amount)
    }

    @Step private func sample(_ id: Int) -> Int { id }
    @Step private mutating func put(_ amount: Int, plus other: Int) { total = amount + other }
}

@TLAModel struct CheckedOptionalBranches {
    private(set) var value = 2
    private(set) var seen: [Int] = []

    @Process private static func run() async throws {
        while let number = try await sample() {
            try await decrement()
            try await record(number)
        }
    }

    @Step private func sample() -> Progress<Int?> {
        .completed(value > 0 ? (value == 1 ? .some(5) : .some(value)) : .none)
    }
    @Step private mutating func decrement() { value -= 1 }
    @Step private mutating func record(_ number: Int) { seen.append(number) }
}
