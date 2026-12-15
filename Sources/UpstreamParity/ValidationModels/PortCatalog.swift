import SwiftTLA
import SwiftTLACompiler

public struct PortModel: Sendable {
    package let id: String
    package let file: String
    package let declaration: String
    package let scenarios: @Sendable () throws -> [any ModelValidationScenario]

    public init<Scenario: ModelValidationScenario>(id: String, file: String, scenarios: @escaping @Sendable () throws -> [Scenario]) {
        self.id = id
        self.file = file
        declaration = Scenario.modelDeclarationName
        self.scenarios = { try scenarios() }
    }
}

public struct PortAssumptions: Sendable {
    package let id: String
    package let file: String
    package let declaration: String
    package let scenarios: @Sendable () throws -> [any AssumptionValidationScenario]
    public init<Scenario: AssumptionValidationScenario>(id: String, file: String, declaration: String, scenarios: @escaping @Sendable () throws -> [Scenario]) {
        self.id = id
        self.file = file
        self.declaration = declaration
        self.scenarios = { try scenarios() }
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
        public enum Container: Sendable { case sequence, set }
        package let containers: [Container]
        package let fields: [String]
        public init(in containers: [Container] = [], fields: [String]) {
            self.containers = containers
            self.fields = fields
        }
    }

    package let referenceTuples: [String: [String: TupleRecord]]
    package let referenceRecords: [String: IndexedRecord]
    /// Cases whose reference spec names every step only by its next-state relation, as TLC reports it,
    /// so the comparison with that spec matches states and edges without action names.
    package let unnamedReferenceActions: Set<String>
    /// The declarations the ports' model plugin links, so the corpus compiles each port as its plugin does.
    package let linked: [any TLALinked.Type]

    public init(modelDirectory: String = "", models: [PortModel] = [], assumptions: [PortAssumptions] = [],
                refinements: [String: String] = [:], linked: [any TLALinked.Type] = TLAStandardLibrary.linked,
                referenceRecords: [String: IndexedRecord] = [:], referenceTuples: [String: [String: TupleRecord]] = [:],
                unnamedReferenceActions: Set<String> = []) {
        self.modelDirectory = modelDirectory
        self.models = models
        self.assumptions = assumptions
        self.refinements = refinements
        self.linked = linked
        self.referenceRecords = referenceRecords
        self.referenceTuples = referenceTuples
        self.unnamedReferenceActions = unnamedReferenceActions
    }
}
