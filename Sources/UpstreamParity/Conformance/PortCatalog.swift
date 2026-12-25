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
                freezing: FreezeOnFirstHit<Machine.State>? = nil) {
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
                freezing: FreezeOnFirstHit<Machine.State>? = nil) {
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

public struct PortModel: Sendable {
    package let id: String
    package let file: String
    package let declaration: String
    package let machine: ObjectIdentifier
    package let scenarios: @Sendable () throws -> [any ModelValidationScenario]

    public init<Machine: StateMachine>(id: String, file: String, checks: @escaping @Sendable () throws -> [PortCheck<Machine>]) {
        self.id = id
        self.file = file
        declaration = Machine._modelDeclarationName
        machine = ObjectIdentifier(Machine.self)
        scenarios = { try checks().map(\.request) }
    }

    package init<Machine: StateMachine>(id: String, file: String,
                                        scenarios: @escaping @Sendable () throws -> [CheckRequest<Machine>]) {
        self.id = id
        self.file = file
        declaration = Machine._modelDeclarationName
        machine = ObjectIdentifier(Machine.self)
        self.scenarios = { try scenarios() }
    }
}

public struct PortAssumptions: Sendable {
    package let id: String
    package let file: String
    package let declaration: String
    package let scenarios: @Sendable () throws -> [any AssumptionValidationScenario]
    package let compilationIdentity: String
    public init(id: String, file: String, declaration: String, compilationIdentity: String,
                checks: @escaping @Sendable () throws -> [PortAssumptionCheck]) {
        self.id = id
        self.file = file
        self.declaration = declaration
        self.compilationIdentity = compilationIdentity
        scenarios = { try checks().map(\.request) }
    }
}

/// The installed checker's inputs. Each invocation supplies the ports it compiled.
public struct PortCatalog: Sendable {
    @TaskLocal public static var current = PortCatalog()

    package let modelDirectory: String
    package let models: [PortModel]
    package let assumptions: [PortAssumptions]
    package let refinements: [String: String]
    /// On upstream graph input only, wrap each indexed value in a one-field process record.
    public struct IndexedRecord: Sendable {
        package let field: String
        package let record: String
        public init(field: String, record: String) {
            self.field = field
            self.record = record
        }
    }

    /// Each published tuple position maps to one field of a port's record.
    public struct TupleRecord: Sendable {
        /// `domain` is a function whose keys are the tuples; `values` is a function whose values hold them, each
        /// mapped with its key kept.
        public enum Container: Sendable { case sequence, set, domain, values }
        package let containers: [Container]
        package let fields: [String]
        public init(in containers: [Container] = [], fields: [String]) {
            self.containers = containers
            self.fields = fields
        }
    }

    /// Upstream holds one of several kinds of value untagged; the port wraps each in the case of an enum whose
    /// only payload is that value, `[tag |-> name, values |-> <<v>>]`. Every case must tag some value of the
    /// complete reference graph, and no two cases may share a tag.
    public struct UntaggedVariant: Sendable {
        /// From the variable to the union's positions: every value of a function, or one record field.
        public enum Step: Sendable { case values, field(String) }
        /// `named` is one model value that stands for a case without a payload, `[tag |-> name]`.
        public enum Kind: Hashable, Sendable { case record, modelValue, integer, set, named(String) }
        package let path: [Step]
        package let cases: [Kind: String]
        public init(at path: [Step] = [], cases: [Kind: String]) {
            self.path = path
            self.cases = cases
        }
    }

    /// Upstream PlusCal keeps every process's position in one function over `ProcSet`; a port has one position per
    /// process. A family's position is that function restricted to the family's members. Each other process is keyed
    /// here by its formal name, with its `ProcSet` id. Where upstream names one position for steps of several
    /// processes, `labels` gives, per process, the port's step for each upstream label that process holds.
    public struct ProcessCounter: Sendable {
        package let field: String
        package let ids: [String: TLAValue]
        package let labels: [String: [String: String]]
        public init(field: String = "pc", ids: [String: TLAValue] = [:], labels: [String: [String: String]] = [:]) {
            self.field = field
            self.ids = ids
            self.labels = labels
        }
    }

    package let referenceTuples: [String: [String: TupleRecord]]
    package let referenceRecords: [String: IndexedRecord]
    /// Strings an upstream configuration substitutes for the spec's uninterpreted constants, which the port
    /// keeps as the model values of the same names.
    package let referenceConstants: [String: Set<String>]
    package let referenceVariants: [String: [String: UntaggedVariant]]
    /// Values in one variable that upstream spells another way, each replaced wherever it occurs by the port's
    /// spelling. The replacement must be one-to-one: the comparison refuses a table whose outputs repeat, or
    /// whose output equals a value it leaves alone.
    package let referenceValues: [String: [String: [TLAValue: TLAValue]]]
    package let referenceCounters: [String: ProcessCounter]
    /// Upstream prints a tuple where the port prints a record of the same values. One field order for each value
    /// the case prints, in print order: the record printed there must have exactly those fields, and becomes the
    /// tuple of their values in that order.
    package let referencePrintedTuples: [String: [[String]]]
    /// Cases whose reference spec names every step only by its next-state relation, as TLC reports it,
    /// so the comparison with that spec matches states and edges without action names.
    package let unnamedReferenceActions: Set<String>
    /// Cases whose reference spec names some steps only by its next-state relation, as TLC reports it: the port
    /// actions listed for a case, by name, compare as that one `Next`, and every other action matches by name.
    package let mergedReferenceActions: [String: Set<String>]
    /// For an unnamed case whose next-state relation is not called `Next`, the name TLC reports for every step
    /// (HDiskSynod's `HNext`). Every reference step must carry exactly this name.
    package let referenceNextNames: [String: String]
    /// Inputs checked with the installed port target. Paths are relative to its model directory.
    public struct Sources: Sendable {
        package let module: String
        package let digests: [String: String]
        package let shared: [String]
        package let libraries: [String: [String]]

        public init(module: String, digests: [String: String], shared: [String] = [], libraries: [String: [String]] = [:]) {
            self.module = module
            self.digests = digests
            self.shared = shared
            self.libraries = libraries
        }
    }
    package let sources: Sources?

    public init(modelDirectory: String = "", models: [PortModel] = [], assumptions: [PortAssumptions] = [],
                refinements: [String: String] = [:], sources: Sources? = nil,
                referenceRecords: [String: IndexedRecord] = [:], referenceTuples: [String: [String: TupleRecord]] = [:],
                referenceConstants: [String: Set<String>] = [:], referenceVariants: [String: [String: UntaggedVariant]] = [:],
                referenceValues: [String: [String: [TLAValue: TLAValue]]] = [:],
                referenceCounters: [String: ProcessCounter] = [:], referencePrintedTuples: [String: [[String]]] = [:],
                unnamedReferenceActions: Set<String> = [],
                mergedReferenceActions: [String: Set<String>] = [:], referenceNextNames: [String: String] = [:]) {
        self.modelDirectory = modelDirectory
        self.models = models
        self.assumptions = assumptions
        self.refinements = refinements
        self.sources = sources
        self.referenceRecords = referenceRecords
        self.referenceTuples = referenceTuples
        self.referenceConstants = referenceConstants
        self.referenceVariants = referenceVariants
        self.referenceValues = referenceValues
        self.referenceCounters = referenceCounters
        self.referencePrintedTuples = referencePrintedTuples
        self.unnamedReferenceActions = unnamedReferenceActions
        self.mergedReferenceActions = mergedReferenceActions
        self.referenceNextNames = referenceNextNames
    }
}
