@testable import SwiftTLA
import Testing

struct FiniteDomainOperationsModelTests {
    private func product(width: Int, radix: Int) -> Set<[Int]> {
        var points: [[Int]] = [[]]
        for _ in 0..<width {
            points = points.flatMap { prefix in (0..<radix).map { prefix + [$0] } }
        }
        return Set(points)
    }

    @Test("ranked enumeration equals an independent Cartesian product", arguments: 0...3, 0...3)
    func matchesCartesianProduct(width: Int, radix: Int) throws {
        let expected = product(width: width, radix: radix)
        let cardinality = FiniteDomainOperations.cardinality(dimensions: width, radix: radix, limit: Int.max)
        #expect(cardinality == expected.count)
        #expect(Set((0..<cardinality).map { FiniteDomainOperations.digits(rank: $0, dimensions: width, radix: radix) }) == expected)
        let scenario = CheckRequest<FiniteDomainOperations>("product", configuration: .init(
            dimensions: width, radix: radix, bound: 100, requested: 0, sample: false),
            checking: Set(FiniteDomainOperations.Property.allCases), deadlock: nil)
        let graph = try scenario.explore(maximumStates: 1000)
        #expect(graph.safetyViolations.isEmpty)
        let terminal = graph.transitions.keys.filter { $0.phase == .done }
        #expect(terminal.count == 1 && terminal.first?.points == expected)
    }

    @Test("sampling never exceeds the requested distinct support; all points are taken when fewer are available", arguments: 0...5)
    func checksSampling(requested: Int) throws {
        let scenario = CheckRequest<FiniteDomainOperations>("sample", configuration: .init(
            dimensions: 2, radix: 2, bound: 100, requested: requested, sample: true),
            checking: Set(FiniteDomainOperations.Property.allCases), deadlock: nil)
        let graph = try scenario.explore(maximumStates: 1000)
        #expect(graph.safetyViolations.isEmpty)
        let terminal = graph.transitions.keys.filter { $0.phase == .done }
        #expect(!terminal.isEmpty && terminal.allSatisfy { $0.points.count + $0.picked.count == min(requested, 4) })
    }

    @Test("a premature enumeration or undersized completed sample violates its independent claim")
    func rejectsIncompleteSupport() throws {
        let configuration = FiniteDomainOperations.Configuration(dimensions: 2, radix: 2, bound: 100, requested: 0, sample: false)
        var machine = try FiniteDomainOperations.makeMachine(configuration: configuration)
        try machine.send(.begin)
        try machine.send(.enumerate)
        let incomplete = machine.replacing(phase: .done)
        #expect(try incomplete.violatedInvariants(checking: [.completedEnumerationHasEveryPoint], atLevel: 1)
            == [.completedEnumerationHasEveryPoint])
        let sample = FiniteDomainOperations.Configuration(dimensions: 2, radix: 2, bound: 100, requested: 2, sample: true)
        let empty = try FiniteDomainOperations.makeMachine(configuration: sample)
        let undersized = empty.replacing(phase: .done)
        #expect(try undersized.violatedInvariants(checking: [.sampleHasRequestedCardinality], atLevel: 1)
            == [.sampleHasRequestedCardinality])
    }

    @Test("ordered native sets preserve binary mask order and the last Cartesian key varies fastest")
    func preservesMaterializationOrder() throws {
        enum Subsets: _NativeSetIdentity {
            static func equal(_ lhs: _NativeSet<Int>, _ rhs: _NativeSet<Int>) -> Bool { lhs == rhs }
            static func hash(_ value: _NativeSet<Int>, into hasher: inout Hasher) { value.hash(into: &hasher) }
        }
        let subsets = try _NativeMachineOperations.powerSet(_NativeSet<Int>([1, 2, 3]), forming: _NativeSet<Subsets>.self)
        #expect(subsets.map(Array.init) == [[], [1], [2], [1, 2], [3], [1, 3], [2, 3], [1, 2, 3]])

        enum Functions: _NativeSetIdentity {
            static func equal(_ lhs: _NativeDictionary<Int, Int>, _ rhs: _NativeDictionary<Int, Int>) -> Bool { lhs == rhs }
            static func hash(_ value: _NativeDictionary<Int, Int>, into hasher: inout Hasher) { value.hash(into: &hasher) }
        }
        let functions = try _NativeMachineOperations.functionSet(_NativeSet<Int>([4, 9]), [0, 1], forming: _NativeSet<Functions>.self)
        #expect(functions.map { [$0[4], $0[9]] } == [[0, 0], [0, 1], [1, 0], [1, 1]])
    }

    @Test("cardinality and range boundaries are checked before arithmetic overflow")
    func checksIntegerBounds() {
        #expect(FiniteDomainOperations.cardinality(dimensions: Int.max, radix: 1, limit: Int.max) == 1)
        #expect(FiniteDomainOperations.cardinality(dimensions: Int.max, radix: 2, limit: Int.max) == -1)
        #expect(FiniteDomainOperations.cardinality(dimensions: 3, radix: 3, limit: 26) == -1)
        #expect(FiniteDomainOperations.cardinality(dimensions: 3, radix: 3, limit: 27) == 27)
        #expect(FiniteDomainOperations.rangeDisposition(lower: Int.min, upper: Int.max, maximum: Int.max) == .overflow)
        #expect(FiniteDomainOperations.rangeDisposition(lower: Int.max, upper: Int.min, maximum: Int.max) == .empty)
        #expect(FiniteDomainOperations.rangeDisposition(lower: Int.min, upper: Int.min + 1, maximum: Int.max) == .finite)
        #expect(FiniteDomainOperations.rangeDisposition(lower: -1, upper: Int.max - 1, maximum: Int.max) == .overflow)
        #expect(FiniteDomainOperations.rangeDisposition(lower: -1, upper: Int.max - 2, maximum: Int.max) == .finite)
    }
}

private extension FiniteDomainOperations {
    func replacing(phase phaseValue: Phase? = nil) -> Self {
        Self(dimensions: dimensions, radix: radix, bound: bound, requested: requested, sample: sample,
            phase: phaseValue ?? phase, rank: rank, points: points, picked: picked)
    }
}
