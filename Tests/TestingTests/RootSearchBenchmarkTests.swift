#if canImport(Darwin)
import Darwin
#endif
import Foundation
@testable import SwiftTLA
@testable import SwiftTLATesting
import Testing

private var rootSearchBenchmarkRequested: Bool {
    ProcessInfo.processInfo.environment["SWIFTTLA_ROOT_BENCH"] == "1"
}

struct RootSearchBenchmarkTests {
    private static let environment = ProcessInfo.processInfo.environment

    private struct Sample: Encodable {
        let scenario: String
        let phase: String
        let workers: Int
        let repetition: Int
        let configurationScale: Int
        let preparationMs: Double
        let rootMs: Double
        let concreteRootMs: Double
        let validationMs: Double
        let analyses: Int
        let discoveryStates: Int
        let partitions: Int
        let cacheHits: Int
        let cacheBytes: Int
        let roles: Int
        let classes: Int
        let edges: Int
        let rootStates: Int
        let rootEdges: Int
        let referenceStates: Int
        let referenceEdges: Int
        let rootServiceStates: Int
        let rootServiceKeys: Int
        let starts: Int
        let equivalent: Bool
        let logicalCpus: Int
        let physicalMemoryBytes: UInt64
        let processPeakRssBytes: Int64?
        let os: String
    }

    private struct Arc<Action: Hashable>: Hashable {
        let source: SystemSnapshot
        let action: Action
        let target: SystemSnapshot
    }

    private struct ExpectedLocal {
        let states: Int
        let classes: Int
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

    private static var workerCounts: [Int] {
        guard let value = environment["SWIFTTLA_ROOT_BENCH_WORKERS"] else { return [1, 2, 4, 8] }
        return value.split(separator: ",").compactMap { Int($0) }
    }

    private static func workers(for repetition: Int) -> [Int] {
        let values = workerCounts
        guard !values.isEmpty else { return [] }
        let offset = repetition % values.count
        return Array(values[offset...]) + Array(values.prefix(offset))
    }

    private func emit(
        _ scenario: String, phase: String, workers: Int, repetition: Int, scale: Int,
        plan: LinkedSearch, preparationMs: Double, rootMs: Double, concreteRootMs: Double, validationMs: Double,
        rootStates: Int, rootEdges: Int, referenceStates: Int, referenceEdges: Int,
        rootServiceStates: Int, rootServiceKeys: Int, starts: Int, equivalent: Bool
    ) throws {
        let receipts = plan.roles.compactMap(\.reduction)
        var bytesByHandle: [String: Int] = [:]
        for receipt in receipts {
            if let handle = receipt.handle { bytesByHandle[handle] = receipt.bytes }
        }
        let process = ProcessInfo.processInfo
        let sample = Sample(scenario: scenario, phase: phase, workers: workers, repetition: repetition,
            configurationScale: scale, preparationMs: preparationMs, rootMs: rootMs,
            concreteRootMs: concreteRootMs, validationMs: validationMs,
            analyses: plan.analyses, discoveryStates: plan.discoveryStates, partitions: receipts.filter(\.partitioned).count,
            cacheHits: receipts.filter(\.loaded).count, cacheBytes: bytesByHandle.values.reduce(0, +),
            roles: plan.roles.count, classes: plan.roles.map(\.classes).reduce(0, +), edges: plan.roles.map(\.edges).reduce(0, +),
            rootStates: rootStates, rootEdges: rootEdges, referenceStates: referenceStates, referenceEdges: referenceEdges,
            rootServiceStates: rootServiceStates, rootServiceKeys: rootServiceKeys, starts: starts,
            equivalent: equivalent, logicalCpus: process.activeProcessorCount, physicalMemoryBytes: process.physicalMemory,
            processPeakRssBytes: Self.peakResidentBytes(), os: process.operatingSystemVersionString)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        print("ROOT_BENCH " + String(decoding: try encoder.encode(sample), as: UTF8.self))
        #expect(equivalent, "\(scenario), \(phase), \(workers) workers, repetition \(repetition)")
    }

    private func edges<Spec: SystemSpecification>(
        _ graph: ReachabilityGraph<SystemMachine<Spec>>, using plan: LinkedSearch
    ) throws -> Set<Arc<Spec.Action>> {
        var result: Set<Arc<Spec.Action>> = []
        for (source, edges) in graph.transitions {
            let from = try plan.key(source)
            for edge in edges {
                result.insert(.init(source: from, action: edge.action, target: try plan.key(edge.target)))
            }
        }
        return result
    }

    private func verifyWitnesses<Spec: SystemSpecification>(
        _ checked: SwiftTLA.CheckReport<SystemMachine<Spec>>, request: CheckRequest<SystemMachine<Spec>>,
        root: SystemMachine<Spec>, claims: ClaimSelection<SystemMachine<Spec>>, selected: Set<Spec.Property>
    ) throws -> Bool {
        typealias Machine = SystemMachine<Spec>
        let report = try SwiftTLATesting.CheckReport(model: request.name, search: checked, describedBy: root, claims: claims)
        guard report.outcome == .held,
              report.witnesses.count == selected.intersection(Machine.reachabilityProperties).count else { return false }
        for (name, witness) in report.witnesses {
            guard let property = selected.first(where: { ClaimSelection<Machine>.name($0) == name }) else { return false }
            let turns = witness.steps.compactMap(\.turn)
            guard turns.count == witness.steps.count else { return false }
            try request.verifyLinkedWitness(on: root, property: property, turns: turns)
        }
        return true
    }

    private func run<Spec: SystemSpecification>(
        _ scenario: String, name: String, scale: Int, initial: [SystemMachine<Spec>],
        selected: Set<Spec.Property>, expected: ExpectedLocal?, repetitions: Int, rootLimit: Int
    ) throws {
        typealias Machine = SystemMachine<Spec>
        let root = try #require(initial.first)
        let request = CheckRequest<Machine>(name, checking: selected, deadlock: Machine._checksStopping ? .satisfied : nil, starts: { _ in
            .init(states: initial, failures: [])
        })
        let claims = try ClaimSelection<Machine>(model: name, selection: selected.map(ClaimSelection<Machine>.name))
        let concretePlan = try LinkedSearch()
        let serial = try request.checkReport(initial: initial, maximumStates: rootLimit, rootWorkers: 1)
        guard case .exhausted(let reference) = serial.outcome else { throw LinkedPlanError.incomplete }
        let referenceStates = Set(reference.states)
        let referenceStarts = Set(reference.initialStates)
        let referenceEdges = try edges(reference, using: concretePlan)
        var behavior: [String]?
        var quotientShape: [Int]?

        for repetition in 0..<repetitions {
            for workers in Self.workers(for: repetition) {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: directory) }
                let storage = ReductionStorage(root: directory)

                let concreteStart = DispatchTime.now().uptimeNanoseconds
                let baseline = try request.checkReport(initial: initial, maximumStates: rootLimit, rootWorkers: workers)
                let concreteRootMs = Self.milliseconds(since: concreteStart)
                guard case .exhausted(let full) = baseline.outcome else { throw LinkedPlanError.incomplete }

                for cold in [true, false] {
                    let before = DispatchTime.now().uptimeNanoseconds
                    let plan = try request.linkedSearch(initial: initial, maximumStates: LinkedSearch.defaultMaximumStates, storage: storage, workers: 1)
                    let preparationMs = Self.milliseconds(since: before)
                    let rootStart = DispatchTime.now().uptimeNanoseconds
                    let checked = try request.checkReport(initial: initial, maximumStates: rootLimit, plan: plan, rootWorkers: workers)
                    let rootMs = Self.milliseconds(since: rootStart)
                    let validationStart = DispatchTime.now().uptimeNanoseconds
                    guard case .exhausted(let reduced) = checked.outcome else { throw LinkedPlanError.incomplete }

                    let baselineEdges = try edges(full, using: concretePlan)
                    let fullKeys = try Set(full.states.map(plan.key))
                    let reducedKeys = try Set(reduced.states.map(plan.key))
                    let linkedPositions = Spec.members.indices.filter { Spec.members[$0].isLinked }
                    let serviceStates = linkedPositions.reduce(0) { count, position in
                        count + Set(full.states.map { $0.members[position] }).count
                    }
                    let serviceKeys = linkedPositions.reduce(0) { count, position in
                        count + Set(fullKeys.map { $0.members[position] }).count
                    }
                    let fullStarts = try Set(full.initialStates.map(plan.key))
                    let reducedStarts = try Set(reduced.initialStates.map(plan.key))
                    let fullEdges = try edges(full, using: plan)
                    let reducedEdges = try edges(reduced, using: plan)
                    let receipts = plan.roles.compactMap(\.reduction)
                    let digests = receipts.compactMap(\.behavior)
                    let shape = plan.roles.map(\.classes) + [reduced.states.count, reducedEdges.count]
                    if behavior == nil { behavior = digests }
                    if quotientShape == nil { quotientShape = shape }

                    var equivalent = Set(full.states) == referenceStates && Set(full.initialStates) == referenceStarts
                        && baselineEdges == referenceEdges && fullKeys == reducedKeys && fullStarts == reducedStarts
                        && fullEdges == reducedEdges && digests == behavior && quotientShape == shape
                        && selected.allSatisfy {
                            serial.propertyResults[$0]?.observed == .satisfied
                                && baseline.propertyResults[$0]?.observed == .satisfied
                                && checked.propertyResults[$0]?.observed == .satisfied
                        }
                    equivalent = equivalent && receipts.count == plan.roles.count
                        && receipts.allSatisfy { $0.handle != nil && $0.loaded == !cold }
                        && (cold ? plan.analyses > 0 && plan.discoveryStates > 0 : plan.analyses == 0 && plan.discoveryStates == 0)
                    if let expected {
                        let fallback: String? = expected.classes == expected.states ? "no equivalent states" : nil
                        equivalent = equivalent && plan.roles.count == 1
                            && plan.roles.first?.states == expected.states && plan.roles.first?.classes == expected.classes
                            && plan.roles.first?.fallback == fallback
                            && plan.discoveryStates == (cold ? expected.states : 0)
                            && receipts.filter(\.partitioned).count == (cold ? 1 : 0)
                    }
                    let concreteReplay = try verifyWitnesses(baseline, request: request, root: root, claims: claims, selected: selected)
                    let reducedReplay = try verifyWitnesses(checked, request: request, root: root, claims: claims, selected: selected)
                    equivalent = equivalent && concreteReplay && reducedReplay
                    let validationMs = Self.milliseconds(since: validationStart)
                    try emit(scenario, phase: cold ? "cold" : "warm", workers: workers, repetition: repetition, scale: scale,
                             plan: plan, preparationMs: preparationMs, rootMs: rootMs, concreteRootMs: concreteRootMs,
                             validationMs: validationMs, rootStates: reduced.states.count, rootEdges: reducedEdges.count,
                             referenceStates: referenceStates.count, referenceEdges: referenceEdges.count,
                             rootServiceStates: serviceStates, rootServiceKeys: serviceKeys, starts: initial.count, equivalent: equivalent)
                }
            }
        }
    }

    @Test("Serial and bounded parallel root search on a fulfillment service and contended protocol",
          .enabled(if: rootSearchBenchmarkRequested))
    func benchmark() throws {
        let repetitions = Int(Self.environment["SWIFTTLA_ROOT_BENCH_REPETITIONS"] ?? "1") ?? 1
        let skuCount = Int(Self.environment["SWIFTTLA_ROOT_BENCH_SKUS"] ?? "8") ?? 8
        let depth = Int(Self.environment["SWIFTTLA_ROOT_BENCH_DEPTH"] ?? "9") ?? 9
        let seedCount = Int(Self.environment["SWIFTTLA_ROOT_BENCH_SEED_SKUS"] ?? String(min(4, skuCount - 3))) ?? 4
        let rootLimit = Self.environment["SWIFTTLA_ROOT_BENCH_ROOT_LIMIT"].flatMap(Int.init) ?? LinkedSearch.defaultMaximumStates
        let scenarios = Set((Self.environment["SWIFTTLA_ROOT_BENCH_SCENARIOS"] ??
            "fulfillment_shared,protocol_queue,inventory_triple,inventory_shared").split(separator: ",").map(String.init))
        try #require(repetitions > 0 && (4...12).contains(skuCount) && (6...13).contains(depth))
        try #require(seedCount >= 0 && seedCount <= skuCount - 3)
        try #require((1...LinkedSearch.defaultMaximumStates).contains(rootLimit))
        try #require(!Self.workerCounts.isEmpty && Self.workerCounts.allSatisfy { [1, 2, 4, 8].contains($0) })

        if scenarios.contains("fulfillment_shared") {
            typealias Machine = BenchmarkFulfillmentRoot.Machine
            let subsetCount = 1 << skuCount
            let expected = ExpectedLocal(states: 1 + 4 * (subsetCount - 1), classes: subsetCount)
            try run("fulfillment_shared", name: "BenchmarkFulfillmentRoot", scale: skuCount,
                    initial: Machine.initialMachines(configuration: .init(skuCount: skuCount, priorCandidates: Set(3..<(3 + seedCount)))),
                    selected: Set(Machine.Property.allCases), expected: expected, repetitions: repetitions, rootLimit: rootLimit)
        }
        if scenarios.contains("protocol_queue") {
            typealias Machine = BenchmarkProtocolRoot.Machine
            let histories = (1 << (depth + 1)) - 1
            try run("protocol_queue", name: "BenchmarkProtocolRoot", scale: depth,
                    initial: Machine.initialMachines(configuration: .init(depth: depth)),
                    selected: Set(Machine.Property.allCases), expected: .init(states: histories, classes: histories),
                    repetitions: repetitions, rootLimit: rootLimit)
        }
        if scenarios.contains("inventory_triple") {
            typealias Machine = TripleScopeStore.Machine
            try run("inventory_triple", name: "TripleScopeStore", scale: 3, initial: Machine.initialMachines(),
                    selected: Set(Machine.Property.allCases), expected: nil, repetitions: repetitions, rootLimit: rootLimit)
        }
        if scenarios.contains("inventory_shared") {
            typealias Machine = ReducedInventoryStore.Machine
            let selected: Set<Machine.Property> = [
                .noDoubleAllocation, .successRequiresAnswer, .exactlyOneAfterBothAnswers, .checkoutWins, .warehouseWins
            ]
            try run("inventory_shared", name: "ReducedInventoryStore", scale: 2, initial: Machine.initialMachines(),
                    selected: selected, expected: nil, repetitions: repetitions, rootLimit: rootLimit)
        }
    }
}
