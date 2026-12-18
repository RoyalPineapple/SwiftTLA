import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ConfiguredCounter {
    package enum Process: String, FiniteTLAValueDomain { case only }

    @TLADomain(IntRange(1, through: 100)) package let limit: Int
    package let stopAtLimit: Bool

    private(set) package var value = 0
    private(set) package var previous = 0
    private(set) package var copied = 0

    @SwiftTLAMacros.Process("Counter")
    private static func count(@In(Set<Process>([.only])) id: Process) async throws {
        try await advance(id)
    }

    @TLAName("advance")
    private mutating func advance(_ id: Process) throws -> Progress<Void> {
        try require(value < limit)
        let saved = value
        value += 1
        previous = saved
        copied = value
        assert(previous == saved && copied == saved + 1)
        if stopAtLimit && value == limit {
            return .completed()
        } else {
            return .pending
        }
    }

    @TLAName("OrderedCopy") @Invariant var orderedCopy: Bool { copied == value }
    @TLAName("Bounded") @Invariant var bounded: Bool { value <= limit }
    @TLAName("AtLimit") @Reachable var atLimit: Bool { value == limit }

    package static func scenarios() throws -> [Machine.ValidationScenario] {
        let properties = Set(Machine.Property.allCases)
        return [
            .run("completesAtTwo", label: "Completes at two", configuration: try .init(limit: 2, stopAtLimit: true), checking: properties),
            .run("deadlocksAtFour", label: "Deadlocks at four", configuration: try .init(limit: 4, stopAtLimit: false),
                 checking: properties, deadlock: .violated)
        ]
    }
}
