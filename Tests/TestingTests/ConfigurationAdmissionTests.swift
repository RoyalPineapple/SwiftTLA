@testable import CheckFixtures
@testable import SwiftTLA
import SwiftTLATesting
import Testing

struct ConfigurationAdmissionTests {
    @Test("The leaf and the actual holder each ask their own fixed getter")
    func configuredOwners() throws {
        typealias Machine = _CheckedSubject<BoundedAdmissionHolder>
        for rejected in [0, 3] {
            #expect(throws: ExplorationError.assumptionViolated) {
                try Machine.initialMachines(configuration: .init(ceiling: rejected))
            }
        }
        let admitted = try Machine.initialMachines(configuration: .init(ceiling: 2))
        let graph = try ReachabilityGraph(initialMachines: admitted, maximumStates: 3,
            checking: .init(properties: [], checkDeadlock: false))
        #expect(graph.stateCount == 3)
        #expect(Machine.stateConstraintNames.isEmpty)
    }

    @Test("An empty start domain does not hide a disjoint member's false setting")
    func zeroProduct() throws {
        typealias Machine = _CheckedSubject<AdmissionWithEmptyPeer>
        #expect(throws: ExplorationError.assumptionViolated) {
            try Machine.initialMachines(configuration: .init(ids: [], bound: 0))
        }
        let empty = try Machine.initialMachines(configuration: .init(ids: [], bound: 1))
        #expect(empty.isEmpty)
        #expect(throws: ExplorationError.noInitialStates) {
            try ReachabilityGraph(initialMachines: empty, maximumStates: 3)
        }
        let admitted = try Machine.initialMachines(configuration: .init(ids: [0, 1], bound: 1))
        #expect(admitted.count == 2)
    }

    @Test("A fixed getter needs the real author value even when there are no starts")
    func noGetterReceiver() throws {
        typealias Machine = _CheckedSubject<AdmissionNeedsOwner>
        #expect(throws: ModelCompositionError.noAssumptionReceiver(model: "AdmissionNeedsOwner", name: "ordered")) {
            try Machine.initialMachines(configuration: .init(ids: []))
        }
        #expect(try Machine.initialMachines(configuration: .init(ids: [1, 2])).count == 2)
        #expect(throws: ExplorationError.assumptionViolated) {
            try Machine.initialMachines(configuration: .init(ids: [1, 2, 3]))
        }
    }
}

extension ConfigurationAdmissionTests {
    @Test("Network startup checks both declarations, while live startup does not ask a checker question")
    func linkedReceiver() throws {
        typealias Machine = _CheckedSubject<LinkedAdmissionGate>
        for rejected in [0, 3] {
            #expect(throws: ExplorationError.assumptionViolated) {
                try Machine.initialMachines(configuration: .init(count: rejected))
            }
            let app = try Machine(configuredWith: .init(count: rejected))
            #expect(try app._systemModelForStep().count == rejected)
        }
        let starts = try Machine.initialMachines(configuration: .init(count: 2))
        #expect(starts.count == 1)
    }
}

extension ConfigurationAdmissionTests {
    @Test("An empty leaf cannot lend a receiver to its setting getter")
    func emptyLeaf() throws {
        typealias Machine = StandaloneAdmission
        for bound in [0, 1] {
            let check = CheckRequest<Machine>("Empty", configuration: .init(order: [], bound: bound),
                                               checking: [], deadlock: nil)
            #expect(throws: ModelCompositionError.noAssumptionReceiver(model: "StandaloneAdmission", name: "allowed")) {
                try check.checkReport(maximumStates: 4)
            }
        }
        let plain = CheckRequest<AdmissionAlternative>("Empty", configuration: .init(ids: []),
                                                                checking: [], deadlock: nil)
        #expect(throws: ExplorationError.noInitialStates) { try plain.checkReport(maximumStates: 4) }
    }

    @Test("An initializer failure wins over a false assumption, while an explicit choice stands alone")
    func leafFaultPrecedesAdmission() throws {
        typealias Machine = StandaloneAdmission
        let configuration = StandaloneAdmission.Configuration(order: [0, Int.max, -1], bound: 0)
        let selected = try Machine(
            validating: .init(order: configuration.order, bound: configuration.bound, prefix: 0, value: 2),
            configuredWith: configuration)
        #expect(selected.value == 2)
        #expect(try !selected.assumptionsHold())
        #expect(throws: ExplorationError.assumptionViolated) {
            try ReachabilityGraph(initialMachines: [selected], maximumStates: 4)
        }
        let check = CheckRequest<Machine>("Fault", configuration: configuration, checking: [], deadlock: nil)
        do {
            _ = try check.checkReport(maximumStates: 4)
            Issue.record("A fault during startup returned a report")
        } catch let event as InitialEvaluationFailure {
            #expect(event.site == .initializer(1))
            #expect(event.failure == .integerOverflow(.addition, operands: [Int.max, 2]))
        }
    }

    @Test("Standalone admission applies to the whole fixed configuration")
    func standaloneStarts() async throws {
        let good = try await #check(StandaloneAdmission.self, configuration: .init(order: [0, -1], bound: 1))
        #expect(good.outcome == .held)
        #expect(good.distinctStates == 4)
        let different = try StandaloneAdmission.initialMachines(configuration: .init(order: [0, -1], bound: 2))
        let rejected = try StandaloneAdmission.initialMachines(configuration: .init(order: [0, -1], bound: 0))
        #expect(throws: ExplorationError.configurationMismatch) {
            try ReachabilityGraph(initialMachines: [different[0], rejected[1]], maximumStates: 4)
        }
        #expect(throws: ExplorationError.assumptionViolated) {
            try ReachabilityGraph(initialMachines: rejected, maximumStates: 4)
        }
    }
}
