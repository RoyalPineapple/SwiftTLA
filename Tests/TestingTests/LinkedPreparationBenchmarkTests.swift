@testable import CheckFixtures
#if canImport(Darwin)
import Darwin
#endif
import Foundation
@_spi(Checking) @testable import SwiftTLA
@testable import SwiftTLATesting
import Testing

private var linkedPreparationBenchmarkRequested: Bool {
    ProcessInfo.processInfo.environment["SWIFTTLA_LINKED_BENCH"] == "1"
}

struct LinkedPreparationBenchmarkTests {
    private static let environment = ProcessInfo.processInfo.environment
    private static var workerCounts: [Int] {
        guard let value = environment["SWIFTTLA_LINKED_BENCH_WORKERS"] else { return [1, 2, 4, 8] }
        return value.split(separator: ",").compactMap { Int($0) }
    }

    private static func workers(for repetition: Int) -> [Int] {
        let values = workerCounts
        guard !values.isEmpty else { return [] }
        let offset = repetition % values.count
        return Array(values[offset...]) + Array(values.prefix(offset))
    }

    private struct Sample: Encodable {
        let scenario: String
        let phase: String
        let workers: Int
        let repetition: Int
        let preparationMs: Double
        let rootMs: Double?
        let validationMs: Double
        let analyses: Int
        let discoveryStates: Int
        let partitions: Int
        let cacheHits: Int
        let cacheBytes: Int
        let roles: Int
        let classes: Int
        let edges: Int
        let rootStates: Int?
        let rootEdges: Int?
        let referenceStates: Int?
        let referenceEdges: Int?
        let equivalent: Bool
        let logicalCpus: Int
        let physicalMemoryBytes: UInt64
        let processPeakRssBytes: Int64?
        let os: String
    }

    private struct ScenarioScope {
        let offset: Int
        let claims: Set<String>
        let operations: Set<String>
        let path: String

        var numberOfClasses: Int {
            let distinctions = claims.intersection(["highDebug", "oddDebug"]).count
            return 1 + (1 << distinctions)
        }
    }

    private struct LocalScope {
        let spec: ScenarioScope
        let node: LinkedNode
    }

    private struct ExpectedPreparation {
        let roles: [String]
        let operations: [[String]]
        let states: [Int]
        let classes: [Int]
        let analyses: Int
        let discoveryStates: Int
        let partitions: Int

        func matches(_ plan: LinkedSearch, cold: Bool) -> Bool {
            plan.roles.map(\.name) == roles && plan.roles.map { $0.operations ?? [] } == operations
                && plan.roles.map(\.states) == states && plan.roles.map(\.classes) == classes
                && plan.analyses == (cold ? analyses : 0) && plan.discoveryStates == (cold ? discoveryStates : 0)
                && plan.roles.compactMap(\.reduction).filter(\.partitioned).count == (cold ? partitions : 0)
        }
    }

    private struct RootEdge<Spec: SystemSpecification>: Hashable {
        let source: SystemSnapshot<Spec>
        let action: Spec.Action
        let target: SystemSnapshot<Spec>
    }

    private static func milliseconds(since previous: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - previous) / 1_000_000
    }

    private static func peakResidentBytes() -> Int64? {
        #if canImport(Darwin)
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
        return Int64(usage.ru_maxrss)
        #else
        return nil
        #endif
    }

    private func emit(
        _ scenario: String, phase: String, workers: Int, repetition: Int, plan: LinkedSearch,
        preparationMs: Double, rootMs: Double? = nil, validationMs: Double,
        rootStates: Int? = nil, rootEdges: Int? = nil, referenceStates: Int? = nil, referenceEdges: Int? = nil,
        equivalent: Bool
    ) throws {
        let process = ProcessInfo.processInfo
        let summaries = plan.roles.compactMap(\.reduction)
        var bytesByHandle: [String: Int] = [:]
        for summary in summaries {
            if let handle = summary.handle { bytesByHandle[handle] = summary.bytes }
        }
        let sample = Sample(scenario: scenario, phase: phase, workers: workers, repetition: repetition,
            preparationMs: preparationMs, rootMs: rootMs, validationMs: validationMs,
            analyses: plan.analyses, discoveryStates: plan.discoveryStates,
            partitions: summaries.filter(\.partitioned).count, cacheHits: summaries.filter(\.loaded).count,
            cacheBytes: bytesByHandle.values.reduce(0, +), roles: plan.roles.count,
            classes: plan.roles.map(\.classes).reduce(0, +), edges: plan.roles.map(\.edges).reduce(0, +),
            rootStates: rootStates, rootEdges: rootEdges, referenceStates: referenceStates, referenceEdges: referenceEdges,
            equivalent: equivalent, logicalCpus: process.activeProcessorCount,
            physicalMemoryBytes: process.physicalMemory, processPeakRssBytes: Self.peakResidentBytes(),
            os: process.operatingSystemVersionString)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        print("LINKED_BENCH " + String(decoding: try encoder.encode(sample), as: UTF8.self))
        #expect(equivalent, "\(scenario), \(phase), \(workers) workers, repetition \(repetition)")
    }

    private func scopes(families: Int, scopesPerFamily: Int) throws -> [LocalScope] {
        typealias Machine = LinkedPreparationLeaf
        let properties = Array(Machine.Property.allCases)
        var result: [LocalScope] = []
        for offset in 0..<families {
            let machine = try Machine(configuredWith: .init(offset: offset))
            for scope in 0..<scopesPerFamily {
                let claims = Set(["completed", "highDebug", "oddDebug"].enumerated().compactMap {
                    scope & (1 << $0.offset) != 0 ? $0.element : nil
                })
                let operations: Set<String>
                switch scope % 3 {
                case 0: operations = ["reserve"]
                case 1: operations = ["remove"]
                default: operations = ["reserve", "remove"]
                }
                let path = "family\(offset).scope\(scope)"
                let spec = ScenarioScope(offset: offset, claims: claims, operations: operations, path: path)
                let selection = Set(properties.indices.filter { index in
                    Machine.formalPropertyNames[properties[index]].map(claims.contains) ?? false
                })
                let route = SystemLink(role: path, producers: [], receives: true, handler: nil,
                                       dropped: [], capacity: 1, returns: true, operations: operations)
                let node = LinkedNode(path: path, index: result.count, starts: [SystemMemberState(machine)],
                                      route: route, copies: false, bounds: [:], selection: selection,
                                      children: [], reason: nil) { state, positions, query in
                    let leaf = try state.machine(as: Machine.self)
                    let checking = Set(positions.map { properties[$0] })
                    let failed = try leaf.violatedInvariants(checking: checking, atLevel: 1, reading: query)
                    let reached = try leaf.matchedReachabilityProperties(checking: checking, reading: query)
                    return LinkedObservation(refused: [],
                        failed: Set(failed.compactMap { properties.firstIndex(of: $0) }),
                        reached: Set(reached.compactMap { properties.firstIndex(of: $0) }),
                        idle: try leaf.isIdle(reading: query))
                }
                result.append(LocalScope(spec: spec, node: node))
            }
        }
        return result
    }

    /// The leaf's mathematically determined classes, evaluated independently of
    /// the partitioner. Every concrete formal state and class relation must agree.
    private func validateLocal(_ plan: LinkedSearch, scopes: [LocalScope], cold: Bool, families: Int) throws -> Bool {
        let comparison = try plan.comparisonRows()
        let receipts = plan.roles.compactMap(\.reduction)
        let expected = cold ? families * 41 : 0
        guard plan.discoveryStates == expected, plan.analyses == (cold ? families : 0),
              plan.roles.count == scopes.count, comparison.count == scopes.count, receipts.count == scopes.count,
              receipts.allSatisfy({ $0.handle != nil && $0.behavior != nil && $0.loaded == !cold }),
              receipts.filter(\.partitioned).count == (cold ? scopes.count : 0) else { return false }
        for index in scopes.indices {
            let spec = scopes[index].spec
            let role = plan.roles[index]
            let compared = comparison[index]
            guard role.name == spec.path, compared.role == spec.path, role.operations == spec.operations.sorted(),
                  role.states == 41, role.edges == 40 * spec.operations.count,
                  role.classes == spec.numberOfClasses, role.fallback == nil,
                  compared.values.count == 41 else { return false }
            var observations: [[Bool]: Int] = [:]
            var blocks: [Int: [Bool]] = [:]
            var seen: Set<TLARecord> = []
            for (record, block) in compared.values {
                guard seen.insert(record).inserted, case .bool(let done)? = record.value(named: "done"),
                      case .int(let debug)? = record.value(named: "debug"),
                      done ? (0...39).contains(debug - spec.offset) : debug == 0 else { return false }
                let offset = debug - spec.offset
                var signature = [done]
                if spec.claims.contains("highDebug") { signature.append(done && offset >= 10) }
                if spec.claims.contains("oddDebug") { signature.append(done && offset % 2 == 1) }
                if let previous = observations[signature], previous != block { return false }
                if let previous = blocks[block], previous != signature { return false }
                observations[signature] = block
                blocks[block] = signature
            }
            guard blocks.count == spec.numberOfClasses else { return false }
        }
        return true
    }

    private func local(_ scenario: String, families: Int, scopesPerFamily: Int, repetitions: Int) throws {
        let local = try scopes(families: families, scopesPerFamily: scopesPerFamily)
        let nodes = local.map(\.node)
        var reference: [String]?
        for repetition in 0..<repetitions {
            for workers in Self.workers(for: repetition) {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: directory) }
                let storage = ReductionStorage(root: directory)
                for cold in [true, false] {
                    let before = DispatchTime.now().uptimeNanoseconds
                    let plan = try LinkedSearch(nodes, limit: 64, storage: storage, workers: workers)
                    let preparationMs = Self.milliseconds(since: before)
                    let validationStart = DispatchTime.now().uptimeNanoseconds
                    let digests = plan.roles.compactMap { $0.reduction?.behavior }
                    if reference == nil { reference = digests }
                    let equivalent = try validateLocal(plan, scopes: local, cold: cold, families: families)
                        && digests == reference
                    let validationMs = Self.milliseconds(since: validationStart)
                    try emit(scenario, phase: cold ? "cold" : "warm", workers: workers, repetition: repetition, plan: plan,
                             preparationMs: preparationMs, validationMs: validationMs, equivalent: equivalent)
                }
            }
        }
    }

    private func rootEdges<Spec: SystemSpecification>(
        _ graph: ReachabilityGraph<SystemSnapshot<Spec>>, using plan: LinkedSearch
    ) throws -> Set<RootEdge<Spec>> {
        var result: Set<RootEdge<Spec>> = []
        for (source, edges) in graph.transitions {
            let from = try plan.key(source)
            for edge in edges {
                result.insert(.init(source: from, action: edge.action, target: try plan.key(edge.target)))
            }
        }
        return result
    }

    /// Exercise the ordinary composed checking entry points, then compare every
    /// projected row, selected verdict and concrete reachability witness.
    private func composed<Spec: SystemSpecification>(
        _ scenario: String, name: String, initial: [SystemSnapshot<Spec>], selected: Set<Spec.Property>,
        repetitions: Int, expected: ExpectedPreparation? = nil
    ) throws where Spec.Configuration == EmptyModelConfiguration {
        typealias Machine = SystemSnapshot<Spec>
        let root = try #require(initial.first)
        let request = CheckRequest<Machine>(name, checking: selected, deadlock: nil)
        let limit = 1_000_000
        let concrete = try request.checkReport(initial: initial, maximumStates: limit)
        guard case .exhausted(let full) = concrete.outcome else { throw LinkedPlanError.incomplete }
        let referenceEdges = full.transitions.values.reduce(0) { $0 + $1.count }
        let claims = try ClaimSelection<Machine>(model: name, selection: selected.map(ClaimSelection<Machine>.name))
        var reference: [String]?
        var counts: [Int]?
        for repetition in 0..<repetitions {
            for workers in Self.workers(for: repetition) {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: directory) }
                let storage = ReductionStorage(root: directory)
                for cold in [true, false] {
                    let before = DispatchTime.now().uptimeNanoseconds
                    let plan = try request.linkedSearch(initial: initial, maximumStates: limit, storage: storage, workers: workers)
                    let preparationMs = Self.milliseconds(since: before)
                    let rootStart = DispatchTime.now().uptimeNanoseconds
                    let checked = try request.checkReport(initial: initial, maximumStates: limit, plan: plan)
                    let rootMs = Self.milliseconds(since: rootStart)
                    let validationStart = DispatchTime.now().uptimeNanoseconds
                    guard case .exhausted(let reduced) = checked.outcome else { throw LinkedPlanError.incomplete }
                    let prepared = try Set(full.states.map(plan.key))
                    let actual = try Set(reduced.states.map(plan.key))
                    let expectedStart = try Set(full.initialStates.map(plan.key))
                    let actualStart = try Set(reduced.initialStates.map(plan.key))
                    let fullEdges = try rootEdges(full, using: plan)
                    let reducedEdges = try rootEdges(reduced, using: plan)
                    let report = try SwiftTLATesting.CheckReport(model: name, search: checked, describedBy: root, claims: claims)
                    let digests = plan.roles.compactMap { $0.reduction?.behavior }
                    let shape = plan.roles.map(\.classes) + [reduced.states.count, reducedEdges.count]
                    if reference == nil { reference = digests }
                    if counts == nil { counts = shape }
                    var equivalent = prepared == actual && expectedStart == actualStart && fullEdges == reducedEdges
                        && digests == reference && shape == counts && digests.count == plan.roles.count
                        && selected.allSatisfy {
                            checked.propertyResults[$0]?.observed == .satisfied && concrete.propertyResults[$0]?.observed == .satisfied
                        }
                        && report.witnesses.count == selected.intersection(Machine.reachabilityProperties).count
                    let receipts = plan.roles.compactMap(\.reduction)
                    equivalent = equivalent && receipts.count == plan.roles.count
                        && receipts.allSatisfy { $0.handle != nil && $0.loaded == !cold }
                        && (cold ? plan.analyses > 0 && plan.discoveryStates > 0 : plan.analyses == 0 && plan.discoveryStates == 0)
                    if let expected {
                        equivalent = equivalent && expected.matches(plan, cold: cold)
                    }
                    for (name, witness) in report.witnesses {
                        guard let goal = selected.first(where: { ClaimSelection<Machine>.name($0) == name }) else {
                            equivalent = false
                            continue
                        }
                        let turns = witness.steps.compactMap(\.turn)
                        if turns.count != witness.steps.count {
                            equivalent = false
                        } else {
                            try request.verifyLinkedWitness(initial: initial, property: goal, turns: turns)
                        }
                    }
                    let validationMs = Self.milliseconds(since: validationStart)
                    try emit(scenario, phase: cold ? "cold" : "warm", workers: workers, repetition: repetition, plan: plan,
                             preparationMs: preparationMs, rootMs: rootMs, validationMs: validationMs,
                             rootStates: reduced.states.count, rootEdges: reducedEdges.count,
                             referenceStates: full.states.count, referenceEdges: referenceEdges, equivalent: equivalent)
                }
            }
        }
    }

    @Test("Serial and bounded parallel linked preparation, cold and warm",
          .enabled(if: linkedPreparationBenchmarkRequested))
    func benchmark() throws {
        let repetitions = Int(Self.environment["SWIFTTLA_LINKED_BENCH_REPETITIONS"] ?? "1") ?? 1
        try #require(repetitions > 0)
        try #require(!Self.workerCounts.isEmpty && Self.workerCounts.allSatisfy { [1, 2, 4, 8].contains($0) })
        try local("compatible_scopes", families: 1, scopesPerFamily: 8, repetitions: repetitions)
        try local("independent_families", families: 8, scopesPerFamily: 1, repetitions: repetitions)
        try local("combined_width", families: 4, scopesPerFamily: 4, repetitions: repetitions)
        let combined = ExpectedPreparation(roles: ["firstReserve", "firstRemove", "secondReserve", "secondRemove"],
            operations: [["reserve"], ["remove"], ["reserve"], ["remove"]], states: [7, 7, 7, 7],
            classes: [2, 2, 2, 2], analyses: 2, discoveryStates: 14, partitions: 4)
        try composed("combined_root", name: "LinkedPreparationCombinedRoot", initial: _CheckedSubject<LinkedPreparationCombinedRoot>.initialMachines(),
                     selected: Set(_CheckedSubject<LinkedPreparationCombinedRoot>.Property.allCases), repetitions: repetitions, expected: combined)
        try composed("three_levels", name: "ThreeLevels", initial: _CheckedSubject<ThreeLevels>.initialMachines(),
                     selected: Set(_CheckedSubject<ThreeLevels>.Property.allCases), repetitions: repetitions)
        let shared: Set<_CheckedSubject<ReducedInventoryStore>.Property> = [
            .noDoubleAllocation, .successRequiresAnswer, .exactlyOneAfterBothAnswers, .checkoutWins, .warehouseWins
        ]
        try composed("inventory_shared", name: "ReducedInventoryStore", initial: _CheckedSubject<ReducedInventoryStore>.initialMachines(),
                     selected: shared, repetitions: repetitions)
        try composed("inventory_triple", name: "TripleScopeStore", initial: _CheckedSubject<TripleScopeStore>.initialMachines(),
                     selected: Set(_CheckedSubject<TripleScopeStore>.Property.allCases), repetitions: repetitions)
    }
}
