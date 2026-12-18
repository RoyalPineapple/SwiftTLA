import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct CheckingContextTests {
    private struct Registers: Sendable {
        var firstFreeze = 999
        var secondFreeze = 999
    }

    @Test("checking levels start at zero and register writes persist between BFS levels")
    func preservesRunRegisters() throws {
        var context = CheckingContext(registers: Registers())
        #expect(context.level == 0)
        try context.advanceLevel()
        #expect(context.level == 1)
        context.registers.firstFreeze = context.level + 1
        try context.advanceLevel()
        #expect(context.level == 2)
        #expect(context.registers.firstFreeze == 2)
        #expect(context.registers.secondFreeze == 999)
        let independentRun = CheckingContext(registers: Registers())
        #expect(independentRun.level == 0)
        #expect(independentRun.registers.firstFreeze == 999)
    }

    @Test("a handwritten compound register mutation can read the prior value inside its write access")
    func scopesUnclassifiedRegisterMutation() {
        let observations = CheckingContextObservations()
        var context = CheckingContext(registers: Registers(), observations: observations)
        context.registers.firstFreeze += 1
        let access = observations.observed
        #expect(!access.readsRegisters)
        #expect(access.writesRegisters)
        #expect(access.registerMutationMayRead)
        #expect(access.mayDependOnTraversal)
    }

    @Test("a register assignment is classified using the operation the key path performs")
    func distinguishesStoredAndComputedRegisterAssignment() {
        struct Values: Sendable {
            var count = 1
            var accumulates: Int {
                get { count }
                set { count += newValue }
            }
        }

        let storage = CheckingContextObservations()
        var direct = CheckingContext(registers: Values(), observations: storage)
        direct._assignCheckingRegister(7, at: \.count)
        #expect(storage.observed.writesRegisters)
        #expect(!storage.observed.mayDependOnTraversal)
        #expect(direct.registers.count == 7)

        let accessor = CheckingContextObservations()
        var computed = CheckingContext(registers: Values(), observations: accessor)
        computed._assignCheckingRegister(7, at: \.accumulates)
        #expect(accessor.observed.writesRegisters)
        #expect(accessor.observed.registerMutationMayRead)
        #expect(computed.registers.count == 8)
    }

    @Test("generated checking and application calls share transitions and snapshots")
    func sharesGeneratedTransitions() throws {
        let machine = try ConvergingFrontiers.Machine.makeMachine(.init(node: 1))
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        try context.advanceLevel()
        let application = try machine.successors()
        let checking = try machine.successors(checking: &context)
        var streamContext = CheckingContext(registers: try machine.initialCheckingRegisters())
        try streamContext.advanceLevel()
        var streamed: [(action: ConvergingFrontiers.Action, snapshot: ConvergingFrontiers.Machine.Snapshot)] = []
        let found = try machine.visitSuccessors(checking: &streamContext) { action, successor in
            streamed.append((action, successor.snapshot))
            return true
        }
        #expect(found)
        // Each call iterates its own Swift sets, whose order is per instance, so the calls agree as collections.
        func transitions(_ pairs: [(ConvergingFrontiers.Action, ConvergingFrontiers.Machine.Snapshot)]) -> [String] {
            pairs.map { "\($0.0) -> \($0.1)" }.sorted()
        }
        let checked = transitions(checking.map { ($0.action, $0.machine.snapshot) })
        #expect(transitions(application.map { ($0.action, $0.machine.snapshot) }) == checked)
        #expect(transitions(streamed.map { ($0.action, $0.snapshot) }) == checked)
        var stoppedContext = CheckingContext(registers: try machine.initialCheckingRegisters())
        try stoppedContext.advanceLevel()
        var stoppedAfter: [ConvergingFrontiers.Machine.Snapshot] = []
        let stoppedWithSuccessor = try machine.visitSuccessors(checking: &stoppedContext) { _, successor in
            stoppedAfter.append(successor.snapshot)
            return false
        }
        #expect(stoppedWithSuccessor)
        #expect(checking.count > 1)
        #expect(stoppedAfter.count == 1 && checking.contains { $0.machine.snapshot == stoppedAfter[0] })
        #expect(machine.snapshot == (try ConvergingFrontiers.Machine.makeMachine(.init(node: 1))).snapshot)
    }

    @Test("a reached level-dependent transition is scoped even when no register was used")
    func reportsContextLevelRead() throws {
        let start = try TraversalDepthRead.Machine.makeMachine()
        let report = try start.checkReport(properties: [.Advanced], checkDeadlock: false, maximumStates: 1)
        let coverage = report.coverage
        #expect(coverage.stopReason == .stateLimit)
        let access = try #require(coverage.context.traversal?.checkingContextAccess)
        #expect(access.readsLevel && !access.readsRegisters && !access.writesRegisters)
        #expect(coverage.goals[.Advanced] == .reached(atConstraintBoundary: nil))
        #expect(report.description.contains("read the checking level"))
        #expect(report.description.contains("Observed traversal path"))
    }

    @Test("Handwritten inout accesses stay conservatively scoped even with public generated-machine conformance")
    func threadsRunContext() throws {
        let initial = CheckingContextProbe(machine: try ConvergingFrontiers.Machine.makeMachine(.init(node: 1)))
        for _ in 0..<2 {
            let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 130)
            try #require(graph.checkingContextAccess?.registerMutationMayRead == true)
            #expect(graph.checkingContextAccess?.writesRegisters == true)
            #expect(graph.transitions.count == 130)
            #expect(graph.transitions.values.reduce(0) { $0 + $1.count } == 130)
        }
        print("Semantic probe · handwritten-register-mutation · traversal-dependent")
    }
}
