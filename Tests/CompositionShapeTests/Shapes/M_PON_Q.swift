import SwiftTLA
import SwiftTLAMacros

// process=yes inner=owned Bell heldLink=none
@Fair @TLAModel
struct M_PON_Q {
    @Outputs enum Output: Hashable, Sendable { case done }
    private(set) var rung = false
    private(set) var asked = false
    private(set) var innerHeard = false
    @Owned private(set) var inner = Bell()
    @Action mutating func ring() -> Bool {
        inner.ring()
        rung = true
        return rung
    }
    @Action mutating func ask() -> Bool {
        asked = true
        return true
    }
    @Outputs(of: \Self.inner)
    private mutating func innerSaid(_ output: Bell.Output) {
        switch output {
        case .rang:
            innerHeard = true
        }
    }
    @Process private static func run() async throws {
        try await finish()
    }
    @Step private mutating func finish() throws {
        try #when(rung && innerHeard)
        outputs.done()
    }
}
