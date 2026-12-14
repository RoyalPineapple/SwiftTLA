import Foundation
import Crypto

/// Identifies one canonical compiled specification.
public struct CompilationIdentity: Sendable, Hashable, CustomStringConvertible {
    public let value: String

    package init(value: String) {
        self.value = value
    }

    public var description: String { value }
}

public struct CompilationDescription: Sendable, Equatable {
    public let name: String
    public let identity: CompilationIdentity
    public let parameters: [ParameterDescription]
    public let variables: [VariableDescription]
    public let actions: [ActionDescription]
    public let algorithms: [AlgorithmDescription]
    public let invariants: [String]
    public let reachabilityProperties: [String]
    public let temporalProperties: [String]
    public let refinements: [String]
    public let stateConstraint: String?
    public let actionConstraint: String?
    public let procedures: [ProcedureDescription]
    public let controlLocations: [ControlLocationDescription]
    public let imports: [ModuleDescription]

    package init(
        name: String,
        identity: CompilationIdentity,
        parameters: [ParameterDescription],
        variables: [VariableDescription],
        actions: [ActionDescription],
        algorithms: [AlgorithmDescription],
        invariants: [String],
        reachabilityProperties: [String],
        temporalProperties: [String],
        refinements: [String],
        stateConstraint: String?,
        actionConstraint: String?,
        procedures: [ProcedureDescription],
        controlLocations: [ControlLocationDescription],
        imports: [ModuleDescription]
    ) {
        self.name = name
        self.identity = identity
        self.parameters = parameters
        self.variables = variables
        self.actions = actions
        self.algorithms = algorithms
        self.invariants = invariants
        self.reachabilityProperties = reachabilityProperties
        self.temporalProperties = temporalProperties
        self.refinements = refinements
        self.stateConstraint = stateConstraint
        self.actionConstraint = actionConstraint
        self.procedures = procedures
        self.controlLocations = controlLocations
        self.imports = imports
    }
}

public struct ParameterDescription: Sendable, Equatable {
    public let name: String
    public let displayName: String

    package init(name: String, displayName: String) {
        self.name = name
        self.displayName = displayName
    }
}

public struct VariableDescription: Sendable, Equatable {
    public let name: String
    public let displayName: String
    public let sourceOffset: Int?

    package init(name: String, displayName: String, sourceOffset: Int?) {
        self.name = name
        self.displayName = displayName
        self.sourceOffset = sourceOffset
    }
}

public struct ActionDescription: Sendable, Equatable {
    public let name: String
    public let renderedName: String
    public let sourceOffset: Int?

    package init(name: String, renderedName: String, sourceOffset: Int?) {
        self.name = name
        self.renderedName = renderedName
        self.sourceOffset = sourceOffset
    }
}

public struct AlgorithmDescription: Sendable, Equatable {
    public let name: String
    public let displayName: String

    package init(name: String, displayName: String) {
        self.name = name
        self.displayName = displayName
    }
}

public struct ProcedureDescription: Sendable, Equatable {
    public let algorithm: String
    public let name: String
    public let sourceOffset: Int?

    package init(algorithm: String, name: String, sourceOffset: Int?) {
        self.algorithm = algorithm
        self.name = name
        self.sourceOffset = sourceOffset
    }
}

public enum ControlOwnerDescription: Sendable, Equatable {
    case sequential(algorithm: String)
    case process(algorithm: String, declarationOrder: Int, typeName: String)
    case procedure(algorithm: String, name: String)
    case generated(algorithm: String, purpose: String)
}

public struct ControlLocationDescription: Sendable, Equatable {
    public let owner: ControlOwnerDescription
    public let sourceName: String
    public let renderedName: String
    public let sourceOffset: Int?

    package init(owner: ControlOwnerDescription, sourceName: String, renderedName: String, sourceOffset: Int?) {
        self.owner = owner
        self.sourceName = sourceName
        self.renderedName = renderedName
        self.sourceOffset = sourceOffset
    }
}

public struct ModuleDescription: Sendable, Equatable {
    public let name: String
    public let owningRoot: String
    public let structuralPath: [String]

    package init(name: String, owningRoot: String, structuralPath: [String]) {
        self.name = name
        self.owningRoot = owningRoot
        self.structuralPath = structuralPath
    }
}
