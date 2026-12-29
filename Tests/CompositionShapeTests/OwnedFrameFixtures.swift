import SwiftTLA
import SwiftTLAMacros

/// CheckedFamilyRounds with its two bounded loop indices held by another model.
@TLAModel
struct FamilyCounterPart {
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

@TLAModel
struct FamilyCounterHolder {
    @Owned private(set) var reader = FamilyCounterPart()
    private(set) var accepted = false
    @Action mutating func acknowledge() { accepted = true }
}

// As in CheckedFramedRead, save the read across a procedure that overwrites its source.
@TLAModel
struct OwnedFrameReader {
    fileprivate(set) var value = 2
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

@TLAModel
struct OwnedFrameHolder {
    @Owned private(set) var reader = OwnedFrameReader()
    private(set) var accepted = false

    @Action mutating func acknowledge() { accepted = true }
}

extension OwnedFrameHolder {
    /// A second concrete snapshot for the saved-local comparison, outside the declared initial set.
    mutating func seedForFrameTest(_ value: Int) { reader.value = value }
}

@TLAModel
struct OwnedFrameCounter {
    private(set) var offset = 0
    private(set) var recorded = 0

    @Process private static func run() async throws {
        try await begin()
        try await adjusted(7)
        try await finish()
    }

    private mutating func adjusted(_ input: Int) async { await write(input) }
    @Step private func begin() {}
    @Step private mutating func write(_ input: Int) { recorded = input + offset }
    @Step private mutating func finish() { recorded += 1 }

    @Action mutating func setOffset(@In(1...2) offset: Int) { self.offset = offset }
}

/// The own part keeps a saved read. Its action-only child forces the record through a nested system.
@TLAModel
struct EmbeddedFrameReader {
    @Owned private(set) var marker = FrameMarker()
    private(set) var observed = 0

    @Process private static func run() async throws {
        let saved = try await sample()
        try await record(saved)
    }

    @Step private func sample() -> Int { 2 }
    @Step private mutating func record(_ saved: Int) { observed = saved }
}

@TLAModel
struct FrameMarker {
    private(set) var marked = false
    @Action mutating func mark() { marked = true }
}

@TLAModel
struct EmbeddedFrameHolder {
    @Owned private(set) var reader = EmbeddedFrameReader()
    private(set) var accepted = false
    @Action mutating func acknowledge() { accepted = true }
}

@TLAModel
struct PassiveStamp {
    private(set) var version = 7
}

@TLAModel
struct StampedReader {
    @Owned private(set) var stamp = PassiveStamp()
    @Owned private(set) var reader = OwnedFrameReader()
}
