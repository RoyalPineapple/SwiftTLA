import SwiftTLA
import SwiftTLAMacros
import Testing

struct ExactExplorationEvidenceTests {
    private typealias Machine = ExactExplorationCounter.Machine
    private typealias Scenario = Machine.ValidationScenario
    private typealias LevelGuard = TraversalLevelGuard.Machine
    private typealias Siblings = TraversalSiblingOrder.Machine
    private typealias Toggle = ExactExplorationToggle.Machine

    @Test("Exact exploration requires complete snapshots, every legal start, exhaustion, and the requested checks")
    func strictScope() throws {
        let scenario = Scenario.run("all starts", checking: [.Bounded], deadlock: nil)
        let exact = try scenario.checkReport(maximumStates: 3, stateComparison: .exact)
        #expect(exact.stateComparison == .exact)
        #expect(exact.context.enumeratesAllInitialStates)
        #expect(Set(exact.startingSnapshots.map(\.state.value)) == [0, 1])
        #expect(exact.coverage.context.traversal?.distinctStates == 3)
        #expect(exact.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]).isEmpty)
        guard case .complete(let completion) = exact.coverage.exactExplorationEvidence(requiring: [.Bounded]) else {
            Issue.record("Expected exact completion from all legal starts")
            return
        }
        #expect(completion.requiredProperties == [.Bounded])
        #expect(!completion.checksDeadlock)
        #expect(completion.coverage.propertyResults[.Bounded]?.observed == .satisfied)
        #expect(completion.coverage.propertyResults[.Bounded]?.expected == .satisfied)
        #expect(exact.coverage.exactExplorationUnmetReasons(requiring: [.BelowTwo], checkDeadlock: true)
            == [.propertiesNotSelected([.BelowTwo]), .deadlockNotSelected])
        #expect(try scenario.explore(maximumStates: 3, stateComparison: .exact).stateComparison == .exact)

        let fingerprint = try scenario.checkReport(maximumStates: 3)
        #expect(fingerprint.stateComparison == .fingerprint64)
        #expect(fingerprint.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]) == [.fingerprintComparison])
        #expect(fingerprint.propertyResults[.Bounded]?.observed == .satisfied)

        let view = try Scenario.run("by parity", checking: [.Bounded], deadlock: nil, view: .parity)
            .checkReport(maximumStates: 3, stateComparison: .fingerprint64)
        #expect(view.stateComparison == .exact)
        #expect(view.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]) == [.projectedSearch])

        let start = try Machine.makeMachine(.init(value: 0))
        let single = try start.checkReport(properties: [.Bounded], checkDeadlock: false, maximumStates: 3,
                                           stateComparison: .exact)
        #expect(single.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]) == [.startsNotExhaustive(.currentSnapshot)])

        let limited = try scenario.checkReport(maximumStates: 1, stateComparison: .exact)
        #expect(limited.stateComparison == .exact)
        #expect(limited.coverage.exactExplorationUnmetReasons(requiring: [.Bounded])
            == [.searchStopped(.stateLimit), .propertiesUndetermined([.Bounded])])

        for scoped in [fingerprint, view, single, limited] {
            guard case .insufficient(let reasons) = scoped.coverage.exactExplorationEvidence(requiring: [.Bounded]) else {
                Issue.record("Issued exact completion with insufficient traversal evidence")
                continue
            }
            #expect(reasons == scoped.coverage.exactExplorationUnmetReasons(requiring: [.Bounded]))
        }
    }

    @Test("A decisive expected violation is preserved even when strict exploration is incomplete")
    func expectedViolation() throws {
        let scenario = Scenario.run("expected counterexample", checking: [], expectingViolations: [.BelowTwo], deadlock: nil)
        let report = try scenario.checkReport(maximumStates: 3, stateComparison: .exact)
        let evidence = report.coverage
        #expect(evidence.propertyResults[.BelowTwo]?.expected == .violated)
        #expect(evidence.propertyResults[.BelowTwo]?.observed == .violated)
        #expect(evidence.selectionSummary == .metWithinScope)
        #expect(evidence.exactExplorationUnmetReasons(requiring: [.BelowTwo]) == [.searchStopped(.counterexample)])
        guard case .insufficient(let reasons) = evidence.exactExplorationEvidence(requiring: [.BelowTwo]) else {
            Issue.record("Issued exact completion for an early expected violation")
            return
        }
        #expect(reasons == [.searchStopped(.counterexample)])
    }

    @Test("Exhaustion cannot substitute a subset of configured roots")
    func actualRootsMustMatch() throws {
        let report = try DroppedRootScenario().checkReport(maximumStates: 3, stateComparison: .exact)
        #expect(report.context.enumeratesAllInitialStates)
        #expect(report.startingSnapshots.count == 2)
        #expect(report.coverage.stopReason == .exhausted)
        #expect(report.coverage.context.traversal?.initialIdentities == 1)
        guard case .insufficient(let reasons) = report.coverage.exactExplorationEvidence(requiring: [.Bounded]) else {
            Issue.record("Issued exact completion after the search dropped a configured start")
            return
        }
        #expect(reasons == [.startsNotExhaustive(.configuredCandidates)])
    }

    @Test("An expectation for a check that never ran leaves the requirements undetermined")
    func expectationWithoutSelection() throws {
        let met = try PartiallySelectedScenario().checkReport(maximumStates: 3, stateComparison: .exact)
        #expect(met.selectionSummary == .metWithinScope)

        // BelowTwo is false at 2 and the search deadlocks there. Neither check is selected, so neither can be met.
        let property = try PartiallySelectedScenario(expectedProperty: .satisfied)
            .checkReport(maximumStates: 3, stateComparison: .exact)
        #expect(property.coverage.stopReason == .exhausted)
        #expect(property.propertyResults[.Bounded]?.observed == .satisfied)
        #expect(property.coverage.omittedProperties == [.BelowTwo])
        #expect(property.selectionSummary == .undetermined)
        #expect(property.description.contains("BelowTwo  NOT CHECKED · expected to hold"))
        #expect(property.coverage.exactExplorationUnmetReasons(requiring: [.Bounded, .BelowTwo])
            == [.propertiesNotSelected([.BelowTwo])])

        let deadlock = try PartiallySelectedScenario(deadlockExpectation: .satisfied)
            .checkReport(maximumStates: 3, stateComparison: .exact)
        #expect(deadlock.deadlockResult == nil)
        #expect(deadlock.selectionSummary == .undetermined)
        #expect(deadlock.description.contains("Deadlock  NOT CHECKED · expected no deadlock"))
        #expect(deadlock.coverage.exactExplorationUnmetReasons(requiring: [.Bounded], checkDeadlock: true)
            == [.deadlockNotSelected])
    }

    @Test("A guard that reads the checking level prevents exact completion of an otherwise identical search")
    func levelReadPreventsExactCompletion() throws {
        for readsLevel in [false, true] {
            let coverage = try LevelGuard.ValidationScenario.run("level guard", configuration: .init(readsLevel: readsLevel),
                checking: [.Bounded], deadlock: nil).checkReport(maximumStates: 2, stateComparison: .exact).coverage
            // The guard holds wherever it is evaluated, so both searches visit the same two states and one step.
            #expect(coverage.stopReason == .exhausted)
            #expect(coverage.context.traversal?.distinctStates == 2)
            #expect(coverage.context.traversal?.retainedTransitions == 1)
            #expect(coverage.propertyResults[.Bounded]?.observed == .satisfied)
            #expect(coverage.context.traversal?.checkingContextAccess.readsLevel == readsLevel)
            switch coverage.exactExplorationEvidence(requiring: [.Bounded]) {
            case .complete: #expect(!readsLevel, "Issued exact completion after a guard read the checking level")
            case .insufficient(let reasons): #expect(readsLevel && reasons == [.traversalDependentBehavior])
            }
        }
    }

    @Test("A guard that reads a shared checking register prevents exact completion in either sibling order")
    func registerReadPreventsExactCompletion() throws {
        for rightFirst in [false, true] {
            for pathLocal in [false, true] {
                let coverage = try Siblings.ValidationScenario.run("siblings",
                    configuration: .init(rightFirst: rightFirst, pathLocal: pathLocal, recordInspection: true),
                    checking: [.Finished, .Nonnegative], deadlock: nil)
                    .checkReport(maximumStates: 5, stateComparison: .exact).coverage
                #expect(coverage.stopReason == .exhausted)
                #expect(coverage.propertyResults[.Nonnegative]?.observed == .satisfied)
                // With the shared register, the order of two siblings decides whether the goal is found.
                if pathLocal || rightFirst {
                    #expect(coverage.goals[.Finished] == .reached(atConstraintBoundary: false))
                } else {
                    #expect(coverage.goals[.Finished] == .notReachedWithinTraversal)
                }
                // Both variants write the register. Only a read makes the search depend on its order.
                #expect(coverage.context.traversal?.checkingContextAccess.writesRegisters == true)
                switch coverage.exactExplorationEvidence(requiring: [.Nonnegative]) {
                case .complete: #expect(pathLocal, "Issued exact completion after a guard read a shared register")
                case .insufficient(let reasons): #expect(!pathLocal && reasons == [.traversalDependentBehavior])
                }
            }
        }
    }

    @Test("A deadlock check is undetermined after the state limit and definite after a complete search")
    func deadlockNeedsCompleteSearch() throws {
        let scenario = Toggle.ValidationScenario.run("toggle", checking: [.Bounded], deadlock: .satisfied)
        let complete = try scenario.checkReport(maximumStates: 2, stateComparison: .exact)
        #expect(complete.deadlockResult?.observed == .satisfied)
        guard case .complete(let completion) = complete.coverage.exactExplorationEvidence(
            requiring: [.Bounded], checkDeadlock: true) else {
            Issue.record("Expected exact completion of a two-state cycle")
            return
        }
        #expect(completion.checksDeadlock)

        let limited = try scenario.checkReport(maximumStates: 1, stateComparison: .exact)
        #expect(limited.deadlockResult?.observed == nil)
        #expect(limited.coverage.exactExplorationUnmetReasons(requiring: [], checkDeadlock: true)
            == [.searchStopped(.stateLimit), .deadlockUndetermined])
        #expect(limited.coverage.exactExplorationUnmetReasons(requiring: []) == [.searchStopped(.stateLimit)])
    }

    @Test("An exhausted custom search that returns no traversal evidence is not an exact completion")
    func missingTraversalEvidence() throws {
        for forwardsChecks in [false, true] {
            let report = try RebuiltChecksScenario(forwardsChecks: forwardsChecks)
                .checkReport(maximumStates: 3, stateComparison: .exact)
            #expect(report.coverage.stopReason == .exhausted)
            #expect(report.stateComparison == .exact)
            #expect(report.propertyResults[.Bounded]?.observed == .satisfied)
            #expect((report.coverage.context.traversal != nil) == forwardsChecks)
            switch report.coverage.exactExplorationEvidence(requiring: [.Bounded]) {
            case .complete: #expect(forwardsChecks, "Issued exact completion without traversal evidence")
            case .insufficient(let reasons): #expect(!forwardsChecks && reasons == [.traversalUnavailable])
            }
        }
    }

    @Test("A scenario whose fairness cannot be evaluated is not an exact completion")
    func unavailableFairness() throws {
        for fails in [false, true] {
            let coverage = try RebuiltChecksScenario(behavior: .specification, failsFairness: fails)
                .checkReport(maximumStates: 3, stateComparison: .exact).coverage
            #expect(coverage.stopReason == .exhausted)
            #expect(coverage.propertyResults[.Bounded]?.observed == .satisfied)
            switch coverage.exactExplorationEvidence(requiring: [.Bounded]) {
            case .complete: #expect(!fails, "Issued exact completion without the scenario's fairness")
            case .insufficient(let reasons): #expect(fails && reasons == [.fairnessUnavailable])
            }
        }
    }

    @Test("A custom search that visits more states than the requested limit is not an exact completion")
    func ignoredStateLimit() throws {
        // The model has three states.
        for limit in [2, 3] {
            let coverage = try RebuiltChecksScenario(ownLimit: 8)
                .checkReport(maximumStates: limit, stateComparison: .exact).coverage
            #expect(coverage.stopReason == .exhausted)
            #expect(coverage.context.traversal?.distinctStates == 3)
            switch coverage.exactExplorationEvidence(requiring: [.Bounded]) {
            case .complete: #expect(limit == 3, "Issued exact completion of a search that ignored its limit")
            case .insufficient(let reasons): #expect(limit == 2 && reasons == [.stateLimitIgnored])
            }
        }
    }

    /// Runs its own search. Without `forwardsChecks` it rebuilds the checks and loses the request for traversal evidence.
    private struct RebuiltChecksScenario: ModelValidationScenario {
        typealias Machine = ExactExplorationCounter.Machine
        typealias Property = Machine.Property

        enum Failure: Error { case fairnessUnavailable }

        var forwardsChecks = true
        var behavior = ModelBehavior.initialAndNext
        var failsFairness = false
        /// A limit the scenario uses in place of the requested one.
        var ownLimit: Int?
        let name = "rebuiltChecks"
        let displayName = "Rebuilt checks"
        let compilationIdentity = ""
        let checking = ModelChecks<Property>(properties: [.Bounded], checkDeadlock: false)
        let expectations: [Property: ValidationExpectation] = [.Bounded: .satisfied]
        let deadlockExpectation: ValidationExpectation? = nil
        let enumeratesAllInitialStates = true
        var formalPropertyNames: [Property: String] { Machine.formalPropertyNames }

        func initialMachines() throws -> [Machine] { try Machine.initialMachines() }

        func fairnessConditions(on machine: Machine) throws -> [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] {
            if failsFairness { throw Failure.fairnessUnavailable }
            return try machine.fairnessConditions()
        }

        func runValidation(initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Property>,
                           stopOnViolation: Bool, stopOnReachability: Bool,
                           fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
                           emit: (MachineValidationEvent<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
            let rebuilt = ModelChecks<Property>(properties: checking.properties, checkDeadlock: checking.checkDeadlock,
                                                stateComparison: checking.stateComparison)
            return try MachineValidator.run(initialMachines: initialMachines, maximumStates: ownLimit ?? maximumStates,
                checking: forwardsChecks ? checking : rebuilt, stopOnViolation: stopOnViolation,
                stopOnReachability: stopOnReachability, fairness: fairness, emit: emit)
        }
    }

    private struct PartiallySelectedScenario: ModelValidationScenario {
        typealias Machine = ExactExplorationCounter.Machine
        typealias Property = Machine.Property

        var expectedProperty: ValidationExpectation?
        var deadlockExpectation: ValidationExpectation?
        let name = "partiallySelected"
        let displayName = "Partially selected"
        let compilationIdentity = ""
        let behavior = ModelBehavior.initialAndNext
        let checking = ModelChecks<Property>(properties: [.Bounded], checkDeadlock: false)
        let enumeratesAllInitialStates = true
        var expectations: [Property: ValidationExpectation] {
            var expectations: [Property: ValidationExpectation] = [.Bounded: .satisfied]
            expectations[.BelowTwo] = expectedProperty
            return expectations
        }
        var formalPropertyNames: [Property: String] { Machine.formalPropertyNames }

        func initialMachines() throws -> [Machine] { try Machine.initialMachines() }
    }

    private struct DroppedRootScenario: ModelValidationScenario {
        typealias Machine = ExactExplorationCounter.Machine
        typealias Property = Machine.Property

        let name = "droppedRoot"
        let displayName = "Dropped root"
        let compilationIdentity = ""
        let behavior = ModelBehavior.initialAndNext
        let checking = ModelChecks<Property>(properties: [.Bounded], checkDeadlock: false)
        let expectations: [Property: ValidationExpectation] = [.Bounded: .satisfied]
        let deadlockExpectation: ValidationExpectation? = nil
        let enumeratesAllInitialStates = true
        var formalPropertyNames: [Property: String] { Machine.formalPropertyNames }

        func initialMachines() throws -> [Machine] { try Machine.initialMachines() }

        func runValidation(initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Property>,
                           stopOnViolation: Bool, stopOnReachability: Bool,
                           fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
                           emit: (MachineValidationEvent<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
            try MachineValidator.run(initialMachines: Array(initialMachines.prefix(1)), maximumStates: maximumStates,
                checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
                fairness: fairness, emit: emit)
        }
    }
}

@TLAModel
struct ExactExplorationCounter {
    var value: Int = oneOf(0...1)

    @Action("advance") mutating func advance() {
        require(value < 2)
        value += 1
    }

    @Invariant("Bounded") var bounded: Bool { value <= 2 }
    @Invariant("BelowTwo") var belowTwo: Bool { value < 2 }
    @StateView("parity") var parity: Int { value % 2 }
}

@TLAModel
struct ExactExplorationToggle {
    var value: Int = 0

    @Action("flip") mutating func flip() { value = 1 - value }

    @Invariant("Bounded") var bounded: Bool { value <= 1 }
}
