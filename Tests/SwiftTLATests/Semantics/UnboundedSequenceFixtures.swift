import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "UnboundedSequence")
struct UnboundedSequenceModel: Sendable {
    private(set) var sequence: [Int] = #anyOf(Array<Int>.all(of: Set([1, 2])))

    @Process("unboundedSequence", label: "UnboundedSequence")
    private static func run() async throws { try await append() }

    @Step private mutating func append() { sequence.append(1) }

    @TLAName("Elements") @Invariant
    var elements: Bool { Array<Int>.all(of: Set([1, 2])).contains(sequence) }
}
