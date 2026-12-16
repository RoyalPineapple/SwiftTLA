import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "UnboundedSequence")
struct UnboundedSequenceModel: Sendable {
    var sequence: [Int] = oneOf(Array<Int>.all(of: Set([1, 2])))

    @Process("unboundedSequence", label: "UnboundedSequence")
    mutating func run() async { await append() }

    mutating func append() { sequence.append(1) }

    @Invariant("Elements")
    var elements: Bool { Array<Int>.all(of: Set([1, 2])).contains(sequence) }
}
