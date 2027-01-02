import SwiftTLA

/// One case of the comparison tool: a native search of a port and the TLC configuration it is compared with. The
/// settings past the claims (`deadlock:`, `behavior:`, `symmetry:`, `checkingMode:`, `freezing:`) are the TLC run's;
/// an author checks a model with `#check`.
public struct PortCheck<Machine: StateMachine>: Sendable {
    package let request: CheckRequest<Machine>

    package init(_ request: CheckRequest<Machine>) { self.request = request }
}

extension PortCheck where Machine: GeneratedModelMachine {
    public init(_ name: String, label: String? = nil, configuration: Machine.Configuration, checking: Set<Machine.Property>,
                expectingViolations: Set<Machine.Property> = [], deadlock: ValidationExpectation? = .satisfied,
                checkingMode: ValidationCheckingMode = .exhaustive, behavior: ModelBehavior = .specification,
                symmetry: String? = nil, view: String? = nil, fairness: String? = nil,
                freezing: FreezeOnFirstHit<Machine>? = nil) {
        request = .init(name, label: label, configuration: configuration, checking: checking,
                        expectingViolations: expectingViolations, deadlock: deadlock, checkingMode: checkingMode,
                        behavior: behavior, symmetry: symmetry, view: view, fairness: fairness, freezing: freezing)
    }
}

extension PortCheck where Machine: GeneratedModelMachine, Machine.Configuration == EmptyModelConfiguration {
    public init(_ name: String, label: String? = nil, checking: Set<Machine.Property>,
                expectingViolations: Set<Machine.Property> = [], deadlock: ValidationExpectation? = .satisfied,
                checkingMode: ValidationCheckingMode = .exhaustive, behavior: ModelBehavior = .specification,
                symmetry: String? = nil, view: String? = nil, fairness: String? = nil,
                freezing: FreezeOnFirstHit<Machine>? = nil) {
        self.init(name, label: label, configuration: EmptyModelConfiguration(), checking: checking,
                  expectingViolations: expectingViolations, deadlock: deadlock, checkingMode: checkingMode,
                  behavior: behavior, symmetry: symmetry, view: view, fairness: fairness, freezing: freezing)
    }
}

/// One evaluation of the assumptions of a port that has no state machine.
public struct PortAssumptionCheck: Sendable {
    package let request: AssumptionCheck

    /// `model` and `compilationIdentity` are the module's generated `_modelDeclarationName` and `_compilationIdentity`.
    public init<Configuration: GeneratedModelConfiguration>(
        _ name: String, label: String? = nil, model: String,
        compilationIdentity: String, configuration: Configuration,
        evaluate: @escaping @Sendable (Configuration) throws -> AssumptionEvaluation) {
        request = .init(name, label: label, model: model, compilationIdentity: compilationIdentity,
                      parameters: { try configuration.formalParameters() }, evaluate: { try evaluate(configuration) })
    }
}

public struct CorpusEntry: Sendable {
    package let id: String
    package let file: String
    package let declaration: String
    package let machine: ObjectIdentifier
    package let owner: Any.Type
    package let scenarios: @Sendable () throws -> [any ModelValidationScenario]

    public init<Machine: StateMachine>(id: String, file: String, checks: @escaping @Sendable () throws -> [PortCheck<Machine>]) {
        self.id = id
        self.file = file
        declaration = Machine._modelDeclarationName
        machine = ObjectIdentifier(Machine.self)
        owner = Machine.SystemModel.self
        scenarios = { try checks().map(\.request) }
    }

    package init<Machine: StateMachine>(id: String, file: String,
                                        scenarios: @escaping @Sendable () throws -> [CheckRequest<Machine>]) {
        self.id = id
        self.file = file
        declaration = Machine._modelDeclarationName
        machine = ObjectIdentifier(Machine.self)
        owner = Machine.SystemModel.self
        self.scenarios = { try scenarios() }
    }
}

public struct PortAssumptions: Sendable {
    package let id: String
    package let file: String
    package let declaration: String
    package let scenarios: @Sendable () throws -> [any AssumptionValidationScenario]
    package let compilationIdentity: String
    package let owner: Any.Type

    public init<Owner: AssumptionModel>(id: String, file: String, owner: Owner.Type,
                                        declaration: String, compilationIdentity: String,
                                        checks: @escaping @Sendable () throws -> [PortAssumptionCheck]) {
        self.id = id
        self.file = file
        self.owner = owner
        self.declaration = declaration
        self.compilationIdentity = compilationIdentity
        scenarios = { try checks().map(\.request) }
    }
}

/// The installed checker's inputs. Each invocation supplies the ports it compiled.
public struct PortCatalog: Sendable {
    @TaskLocal public static var current = PortCatalog()

    package let models: [CorpusEntry]
    package let assumptions: [PortAssumptions]
    public init(models: [CorpusEntry] = [], assumptions: [PortAssumptions] = []) {
        self.models = models
        self.assumptions = assumptions
    }
}
