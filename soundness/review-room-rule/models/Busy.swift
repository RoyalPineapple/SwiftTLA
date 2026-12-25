import SwiftTLA
import SwiftTLAMacros

/// A member that never takes an input: its owned spinner can always take a step.
@TLAModel
struct Spinner {
    private(set) var b = false
    @Process private mutating func run() async throws {
        while true { try await spin() }
    }
    @Step private mutating func spin() { b = !b }
}

@TLAModel
struct M_Busy {
    @Outputs enum Output: Hashable, Sendable { case done }
    @Owned private(set) var s = Spinner()
    private(set) var rung = false
    @Action mutating func ring() {
        rung = true
        outputs.done()
    }
}

/// A member whose owned worker runs once, then lets inputs in.
@TLAModel
struct Once {
    private(set) var ran = false
    @Process private mutating func run() async throws { try await go() }
    @Step private mutating func go() { ran = true }
}

@TLAModel
struct M_Once {
    @Outputs enum Output: Hashable, Sendable { case done }
    @Owned private(set) var w = Once()
    private(set) var rung = false
    @Action mutating func ring() {
        rung = true
        outputs.done()
    }
}

