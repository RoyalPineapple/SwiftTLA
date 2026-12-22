import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ProcessPositionDomainFixture {
    private(set) var observed: Set<Int> = []
    var members: Range<Int> { 0..<2 }

    @Process private static func record(@In(\Self.members) id: Int) async throws {
        try await mark(id)
    }

    @Step private mutating func mark(_ id: Int) {
        observed.insert(id)
    }

    @TLAName("ExactDomain") @Invariant var exactDomain: Bool { positionDomain == Set([0, 1]) }
    @TLAName("SmallerDomain") @Invariant var smallerDomain: Bool { positionDomain == Set([0]) }
    @TLAName("OtherKey") @Invariant var otherKey: Bool { positionDomain == Set([0, 2]) }
}

@TLAModel
struct ScopedProcessPositionFixture {
    private(set) var value = 0

    @Process private static func run() async throws {
        try await prepare(add: 2)
        try await work(3)
        try await finish()
    }

    @TLAName("Shared") @Step private mutating func prepare(add amount: Int) { value += amount }

    @TLAName("Work") private mutating func work(_ amount: Int) async { await update(amount) }

    @TLAName("Shared") @Step private mutating func update(_ amount: Int) { value += amount }

    @Step private mutating func finish() { value += 5 }

    @Invariant var positionMatchesValue: Bool {
        (position == .prepare && value == 0) || (.update == position && value == 2)
            || (position == .finish && value == 5) || (.finished == position && value == 10)
    }

    @TLAName("AtStart") @Reachable var atStart: Bool { position == .prepare && value == 0 }
    @TLAName("InProcedure") @Reachable var inProcedure: Bool { .update == position && value == 2 }
    @TLAName("Complete") @Reachable var complete: Bool { position == .finished && value == 10 }
}
