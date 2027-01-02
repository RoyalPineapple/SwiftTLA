@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

@Suite struct CollectionCardinalityBoundaryTests {
    @Test("Function sampling counts distinct keys and values before choosing functions", .timeLimit(.minutes(1)))
    func repeatedInputsDescribeTheSameFunctionSpace() throws {
        typealias Functions = Set<[Int: Bool]>
        let expected: Functions = [[0: false], [0: true]]
        let keys = [0, 0]
        let values = [false, true, true]
        #expect(try _NativeMachineOperations.randomFunctionInitialSupport(
            upTo: 3, from: keys, to: values, forming: Functions.self) == expected)
        #expect(try _NativeMachineOperations.randomFunctionSubset(
            upTo: 3, from: keys, to: values, forming: Functions.self) == expected)
    }

    @Test("Function-space cardinality uses the output map's key and value identity", .timeLimit(.minutes(1)))
    func modeledIdentityDeterminesTheNumberOfFunctions() throws {
        enum ByParity: _NativeSetIdentity {
            static func equal(_ lhs: Int, _ rhs: Int) -> Bool { (lhs & 1) == (rhs & 1) }
            static func hash(_ value: Int, into hasher: inout Hasher) { hasher.combine(value & 1) }
        }
        typealias Functions = Set<_NativeDictionary<ByParity, ByParity>>
        let expected: Functions = [[1: 4]]
        let functions = try _NativeMachineOperations.randomFunctionSubset(
            upTo: 2, from: Set([1, 3]), to: Set([4, 6]), forming: Functions.self)
        #expect(functions == expected)
    }
}
