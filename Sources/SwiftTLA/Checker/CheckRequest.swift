/// One native search of a model, with everything that selects it: the starts, the claims and what each is expected to
/// do, the fairness, the view, and the settings the comparison tool writes into a TLC configuration.
///
/// `#check` builds one in its child process. The comparison tool and the checker's own tests build them directly.
/// Nothing is generated per model: the machine supplies its views and fairness groups by position.
package struct CheckRequest<Machine: StateMachine>: ModelValidationScenario {
    package typealias Property = Machine.Property

    package let name: String
    package let displayName: String
    package let expectations: [Property: ValidationExpectation]
    package let deadlockExpectation: ValidationExpectation?
    package let checkingMode: ValidationCheckingMode
    package let behavior: ModelBehavior
    /// Formal export only: the native search never applies a symmetry.
    package let selectedSymmetry: String?
    package let fairnessGroup: Int?
    package let view: Int?
    package let globalFreeze: GlobalFreeze?
    private let starts: @Sendable (_ sampled: Bool) throws -> InitialEvaluationOutcomes<Machine>
    private let samplesStarts: Bool
    private let parameters: @Sendable () throws -> TLAStateProjection?
    private let interactions: Interactions
    private var configurationValue: (any Sendable)?

    /// The public-action expectations a search also checks, and their formal contracts for the TLA+ export.
    package struct Interactions: Sendable {
        package let formal: @Sendable () throws -> [FormalPublicActionContract]
        package let check: @Sendable () throws -> [PublicActionResult]

        package init(formal: @escaping @Sendable () throws -> [FormalPublicActionContract],
                     check: @escaping @Sendable () throws -> [PublicActionResult]) {
            self.formal = formal
            self.check = check
        }

        package static var none: Self { .init(formal: { [] }, check: { [] }) }
    }

    /// A search over the machines `starts` returns. `view` and `fairness` name a `@StateView` and a `@Fairness` group of
    /// the model; `symmetry` names a `@Symmetry` for the TLA+ export.
    package init(_ name: String, label: String? = nil, checking: Set<Property>, expectingViolations: Set<Property> = [],
                 deadlock: ValidationExpectation? = .satisfied, checkingMode: ValidationCheckingMode = .exhaustive,
                 behavior: ModelBehavior = .specification, symmetry: String? = nil, view: String? = nil,
                 fairness: String? = nil, globalFreeze: GlobalFreeze? = nil, interactions: Interactions = .none,
                 samplesStarts: Bool = false,
                 parameters: @escaping @Sendable () throws -> TLAStateProjection? = { nil },
                 starts: @escaping @Sendable (_ sampled: Bool) throws -> InitialEvaluationOutcomes<Machine>) {
        self.name = name
        displayName = label ?? name
        var expectations = Dictionary(uniqueKeysWithValues: checking.map { ($0, ValidationExpectation.satisfied) })
        for property in expectingViolations { expectations[property] = .violated }
        self.expectations = expectations
        deadlockExpectation = deadlock
        self.checkingMode = checkingMode
        self.behavior = behavior
        selectedSymmetry = symmetry.map { "Symm" + $0 }
        self.view = view.map { Self.position(of: $0, in: Machine._viewNames, kind: "@StateView") }
        fairnessGroup = fairness.map { Self.position(of: $0, in: Machine._fairnessGroupNames, kind: "@Fairness group") }
        self.globalFreeze = globalFreeze
        self.interactions = interactions
        self.samplesStarts = samplesStarts
        self.parameters = parameters
        self.starts = starts
    }

    private static func position(of name: String, in names: [String], kind: String) -> Int {
        guard let index = names.firstIndex(of: name) else {
            preconditionFailure("\(Machine._modelDeclarationName) has no \(kind) named \(name). It has: \(names)")
        }
        return index
    }

    package static var modelDeclarationName: String { Machine._modelDeclarationName }
    package var compilationIdentity: String { Machine._compilationIdentity }
    package var formalPropertyNames: [Property: String] { Machine.formalPropertyNames }

    package var checking: ModelChecks<Property> {
        .init(properties: Set(expectations.keys), checkDeadlock: deadlockExpectation != nil, globalFreeze: globalFreeze)
    }

    package var usesView: Bool { view != nil }
    package var selectedViewOperator: String? { view.map { Machine._formalViewNames[$0] } }
    package var selectedViewName: String? { view.map { Machine._viewNames[$0] } }
    package var selectedFairnessProfileName: String? { fairnessGroup.map { Machine._formalFairnessGroupNames[$0] } }
    package var usesSampledInitialStates: Bool {
        if samplesStarts, case .simulation = checkingMode { return true }
        return false
    }
    package var enumeratesAllInitialStates: Bool { !usesSampledInitialStates }

    package func externalRunParameters() throws -> TLAStateProjection? { try parameters() }
    package func formalInteractions() throws -> [FormalPublicActionContract] { try interactions.formal() }
    package func checkPublicActions() throws -> [PublicActionResult] { try interactions.check() }

    package func initialOutcomes() throws -> InitialEvaluationOutcomes<Machine> { try starts(usesSampledInitialStates) }
    package func initialMachines() throws -> [Machine] { try _completeNativeInitialOutcomes(initialOutcomes()) }

    package func fairnessConditions(on machine: Machine) throws -> [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] {
        try fairnessGroup.map { try machine._fairnessGroupConditions($0) } ?? machine.fairnessConditions()
    }

    package func runValidation(
        initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = [],
        emit: (MachineValidationEvent<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
        try runValidation(initialOutcomes: .init(states: initialMachines, failures: []), maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
            fairness: fairness, emit: emit)
    }

    package func runValidation(
        initialOutcomes: InitialEvaluationOutcomes<Machine>, maximumStates: Int,
        checking: ModelChecks<Property>, stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] = [],
        emit: (MachineValidationEvent<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
        guard let view else {
            return try MachineValidator.run(initialOutcomes: initialOutcomes, maximumStates: maximumStates,
                checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
                fairness: fairness, emit: emit)
        }
        return try withoutActuallyEscaping(emit) { emit in
            let search = ViewRun(initialOutcomes: initialOutcomes, maximumStates: maximumStates, checking: checking,
                stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability, fairness: fairness, emit: emit)
            try Machine._visitView(view, search)
            guard let summary = search.summary else { throw ExplorationError.configurationMismatch }
            return summary
        }
    }

    package func captureValidation(
        initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Property>,
        stopOnViolation: Bool, stopOnReachability: Bool,
        fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
        observe: (MachineValidationObservation<Machine>) throws -> Void) throws -> MachineValidationSummary<Property> {
        guard let view else {
            return try MachineValidator.capture(initialMachines: initialMachines, maximumStates: maximumStates,
                checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
                fairness: fairness, observe: observe)
        }
        return try withoutActuallyEscaping(observe) { observe in
            let capture = ViewCapture(initialMachines: initialMachines, maximumStates: maximumStates, checking: checking,
                stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability, fairness: fairness, observe: observe)
            try Machine._visitView(view, capture)
            guard let summary = capture.summary else { throw ExplorationError.configurationMismatch }
            return summary
        }
    }

    package func formalIdentityProjection(
        of snapshot: Machine.Snapshot, using machine: Machine,
        atLevel level: Int) throws -> TLAStateProjection {
        guard let view else { return try machine.formalProjection(of: snapshot) }
        return try machine._viewProjection(view, of: snapshot, atLevel: level)
    }
}

extension CheckRequest where Machine: GeneratedModelMachine {
    /// A search of a generated machine from the starts of `configuration`.
    package init(_ name: String, label: String? = nil, configuration: Machine.Configuration, checking: Set<Property>,
                 expectingViolations: Set<Property> = [], deadlock: ValidationExpectation? = .satisfied,
                 checkingMode: ValidationCheckingMode = .exhaustive, behavior: ModelBehavior = .specification,
                 symmetry: String? = nil, view: String? = nil, fairness: String? = nil,
                 freezing: FreezeOnFirstHit<Machine.State>? = nil, interactions: Interactions = .none) {
        self.init(name, label: label, checking: checking, expectingViolations: expectingViolations, deadlock: deadlock,
                  checkingMode: checkingMode, behavior: behavior, symmetry: symmetry, view: view, fairness: fairness,
                  globalFreeze: freezing?.policy, interactions: interactions, samplesStarts: Machine._samplesStarts,
                  parameters: { try configuration.formalParameters() },
                  starts: { try Machine._starts(configuration: configuration, sampled: $0) })
        configurationValue = configuration
    }

    /// The configuration the search starts from.
    package var configuration: Machine.Configuration {
        guard let configuration = configurationValue as? Machine.Configuration else {
            preconditionFailure("every generated-machine request stores its configuration")
        }
        return configuration
    }
}

extension CheckRequest where Machine: GeneratedModelMachine, Machine.Configuration == EmptyModelConfiguration {
    /// A search of a generated machine that has no configuration.
    package init(_ name: String, label: String? = nil, checking: Set<Property>,
                 expectingViolations: Set<Property> = [], deadlock: ValidationExpectation? = .satisfied,
                 checkingMode: ValidationCheckingMode = .exhaustive, behavior: ModelBehavior = .specification,
                 symmetry: String? = nil, view: String? = nil, fairness: String? = nil,
                 freezing: FreezeOnFirstHit<Machine.State>? = nil, interactions: Interactions = .none) {
        self.init(name, label: label, configuration: EmptyModelConfiguration(), checking: checking,
                  expectingViolations: expectingViolations, deadlock: deadlock, checkingMode: checkingMode,
                  behavior: behavior, symmetry: symmetry, view: view, fairness: fairness, freezing: freezing,
                  interactions: interactions)
    }
}

extension CheckRequest.Interactions where Machine: _PublicActionChecking {
    /// The public-action expectations of a generated machine, checked from the starts of `configuration`.
    package init(_ expectations: [PublicActionExpectation<Machine.State, Machine.Action>],
                 configuration: Machine.Configuration) {
        self.init(formal: {
            try PublicActionExpectation._formalContracts(expectations, project: Machine._interactionProjection,
                                                         call: Machine._interactionCall(for:))
        }, check: {
            PublicActionExpectation._checkAll(expectations) { try Machine._interactionMachine($0, configuration: configuration) }
        })
    }
}

extension CheckRequest {
    /// A search of a model with members, from the starts of `configuration`.
    package init<Spec: SystemSpecification>(
        _ name: String, label: String? = nil, configuration: Spec.Configuration, checking: Set<Property>,
        expectingViolations: Set<Property> = [], deadlock: ValidationExpectation? = .satisfied,
        checkingMode: ValidationCheckingMode = .exhaustive, behavior: ModelBehavior = .specification)
    where Machine == SystemMachine<Spec> {
        self.init(name, label: label, checking: checking, expectingViolations: expectingViolations, deadlock: deadlock,
                  checkingMode: checkingMode, behavior: behavior,
                  starts: { _ in .init(states: try Machine.initialMachines(configuration: configuration), failures: []) })
        configurationValue = configuration
    }

    /// A search of a model with members and no configuration.
    package init<Spec: SystemSpecification>(
        _ name: String, label: String? = nil, checking: Set<Property>,
        expectingViolations: Set<Property> = [], deadlock: ValidationExpectation? = .satisfied,
        checkingMode: ValidationCheckingMode = .exhaustive, behavior: ModelBehavior = .specification)
    where Machine == SystemMachine<Spec>, Spec.Configuration == EmptyModelConfiguration {
        self.init(name, label: label, configuration: EmptyModelConfiguration(), checking: checking,
                  expectingViolations: expectingViolations, deadlock: deadlock, checkingMode: checkingMode,
                  behavior: behavior)
    }
}

/// One evaluation of the assumptions of a module that has no state machine, for the comparison tool.
package struct AssumptionCheck: AssumptionValidationScenario {
    package let name: String
    package let displayName: String
    package let modelDeclarationName: String
    package let compilationIdentity: String
    private let parameters: @Sendable () throws -> TLAStateProjection
    private let evaluate: @Sendable () throws -> AssumptionEvaluation

    package init(_ name: String, label: String? = nil, model: String, compilationIdentity: String,
                 parameters: @escaping @Sendable () throws -> TLAStateProjection = { try .init(validating: []) },
                 evaluate: @escaping @Sendable () throws -> AssumptionEvaluation) {
        self.name = name
        displayName = label ?? name
        modelDeclarationName = model
        self.compilationIdentity = compilationIdentity
        self.parameters = parameters
        self.evaluate = evaluate
    }

    package func formalParameters() throws -> TLAStateProjection { try parameters() }
    package func evaluateAssumptions() throws -> AssumptionEvaluation { try evaluate() }
}

extension CheckRequest.Interactions where Machine: _PublicActionChecking, Machine.Configuration == EmptyModelConfiguration {
    package init(_ expectations: [PublicActionExpectation<Machine.State, Machine.Action>]) {
        self.init(expectations, configuration: EmptyModelConfiguration())
    }
}

/// Searches with the `@StateView` a model hands over: states with the same view value are one state.
private final class ViewRun<Machine: StateMachine>: _ViewVisitor {
    let initialOutcomes: InitialEvaluationOutcomes<Machine>
    let maximumStates: Int
    let checking: ModelChecks<Machine.Property>
    let stopOnViolation: Bool
    let stopOnReachability: Bool
    let fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]
    let emit: (MachineValidationEvent<Machine>) throws -> Void
    var summary: MachineValidationSummary<Machine.Property>?

    init(initialOutcomes: InitialEvaluationOutcomes<Machine>, maximumStates: Int, checking: ModelChecks<Machine.Property>,
         stopOnViolation: Bool, stopOnReachability: Bool,
         fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
         emit: @escaping (MachineValidationEvent<Machine>) throws -> Void) {
        self.initialOutcomes = initialOutcomes
        self.maximumStates = maximumStates
        self.checking = checking
        self.stopOnViolation = stopOnViolation
        self.stopOnReachability = stopOnReachability
        self.fairness = fairness
        self.emit = emit
    }

    func visit<Identity: Hashable & Sendable>(identity: (Machine, Int) throws -> Identity,
                                              project: (Identity) throws -> ValidationCaptureIdentity) throws {
        summary = try MachineValidator.run(initialOutcomes: initialOutcomes, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
            fairness: fairness, identity: identity, emit: emit)
    }
}

/// Captures the search with the `@StateView` a model hands over, keeping each state's view value as TLA+.
private final class ViewCapture<Machine: StateMachine>: _ViewVisitor {
    let initialMachines: [Machine]
    let maximumStates: Int
    let checking: ModelChecks<Machine.Property>
    let stopOnViolation: Bool
    let stopOnReachability: Bool
    let fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>]
    let observe: (MachineValidationObservation<Machine>) throws -> Void
    var summary: MachineValidationSummary<Machine.Property>?

    init(initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Machine.Property>,
         stopOnViolation: Bool, stopOnReachability: Bool,
         fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
         observe: @escaping (MachineValidationObservation<Machine>) throws -> Void) {
        self.initialMachines = initialMachines
        self.maximumStates = maximumStates
        self.checking = checking
        self.stopOnViolation = stopOnViolation
        self.stopOnReachability = stopOnReachability
        self.fairness = fairness
        self.observe = observe
    }

    func visit<Identity: Hashable & Sendable>(identity: (Machine, Int) throws -> Identity,
                                              project: (Identity) throws -> ValidationCaptureIdentity) throws {
        summary = try MachineValidator.capture(initialMachines: initialMachines, maximumStates: maximumStates,
            checking: checking, stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability,
            fairness: fairness, identity: identity, project: project, observe: observe)
    }
}
