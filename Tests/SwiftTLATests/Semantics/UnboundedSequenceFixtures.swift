import SwiftTLA
import SwiftTLAMacros

@TLAName("UnboundedSequence") @TLAModel
struct UnboundedSequenceModel: Sendable {
    private(set) var sequence: [Int] = #anyOf(Array<Int>.all(of: Set([1, 2])))

    @TLAName("unboundedSequence") @Process
    private static func run() async throws { try await append() }

    @Step private mutating func append() { sequence.append(1) }

    @TLAName("Elements") @Invariant
    var elements: Bool { Array<Int>.all(of: Set([1, 2])).contains(sequence) }
}
