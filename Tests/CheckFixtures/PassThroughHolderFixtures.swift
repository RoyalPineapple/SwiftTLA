import SwiftTLA
import SwiftTLAMacros

// Held members whose processes pass through turns: a holder needs the whole-target gate read.

/// Nested `if`s whose awaits aren't taken: no await between the two writes to `flag`.
@TLAModel struct ImplicitNestedIf {
    private(set) var flag = false
    private(set) var count = 1

    @Process private mutating func run() async throws {
        flag = true
        let outer = count < 5
        if outer {
            let inner = count == 0
            if inner { try await tick() }
        }
        flag = false
    }

    @Step private mutating func tick() { count = 2 }
}

/// The same process held as a member: its holder runs the passed-through turns in the member's one step.
@TLAModel struct HeldImplicitNestedIf {
    @Owned private(set) var inner = ImplicitNestedIf()
    @TLAName("SawFlag") @Temporal var sawFlag: TemporalProperty { .eventually(inner.flag) }
}

/// A family process with an `if` that awaits for some ids: id 0 waits at start and consume (3 places with done),
/// id 1 also at mark (4), so 12 states.
@TLAModel struct ImplicitFamilyBranch {
    static let ids: Set<Int> = [0, 1]
    private(set) var seen: [Int: Int] = [0: 0, 1: 0]

    @Process private static func run(@In(ids) id: Int) async throws {
        try await start(id)
        let big = id > 0
        if big { try await mark(id) }
        try await consume(id)
    }

    @Step private mutating func start(_ id: Int) {}
    @Step private mutating func mark(_ id: Int) { seen[id] = 1 }
    @Step private mutating func consume(_ id: Int) {}
}

/// The same family held as a member, so its holder runs each id's chained turns in place.
@TLAModel struct HeldImplicitFamilyBranch {
    @Owned private(set) var inner = ImplicitFamilyBranch()
}
