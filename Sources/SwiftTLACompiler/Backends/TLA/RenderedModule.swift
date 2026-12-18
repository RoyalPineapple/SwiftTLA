import Foundation
import Crypto
import SwiftTLA

/// TLA+ output and declaration text shared with authored PlusCal rendering.
package struct RenderedActionFailureSite: Sendable, Equatable {
    package let predicate: String
    package let operation: String?
    package let operands: String?
}

package struct RenderedModule: Sendable, Equatable {
    var moduleReplacements: [TLCModuleReplacement] = []
    package var imports: [TLAModuleFile] = []
    package var importedOwnership: [TLAModuleBundle.OwnershipEntry] = []
    package var dependencies: [TLAModuleBundle.ModuleDependency] = []
    package let moduleName: String
    let moduleNames: [String: String]
    package let source: TLAModuleSource
    package var renderedModuleSource: String { source.text }
    package let constantValues: [ConstantDecl]
    let localDefinitions: [String]
    package let evaluationFailureDeclarations: [String]
    package let initialEvaluationFailure: String?
    package let initialEvaluationFailureRecord: String?
    package let configuration: TLCConfiguration
    package let renderedActions: [RenderedAction]
    package let symbolicActions: [ActionID]
    let definitions: [String]
    let instances: [TLAModuleSource.Section]
    let refinements: [String]
    let properties: [PropertyID: String]
    let constraint: String?
    let actionConstraint: String?
    let ordinaryInitialPredicates: [TLAExpressionSource]
    let selectedInitialPredicates: [TLAExpressionSource]?
    let specificationDefinitions: [RenderedSpecificationDefinition]
    package var temporalObligations: [PropertyID: [_RenderedTemporalObligation]] = [:]
    package var temporalBindingNames: [BinderID: String] = [:]
    package var actionFailureOperators: [String: String] = [:]
    package var orderedActionFailures: [String: [RenderedActionFailureSite]] = [:]
}

public struct RenderedAction: Sendable, Equatable {
    public let sourceName: String
    public let emittedBaseName: String
    public let arguments: [TLAValue]
    public let renderedName: String

    public init(sourceName: String, emittedBaseName: String? = nil,
        arguments: [TLAValue], renderedName: String) {
        self.sourceName = sourceName
        self.emittedBaseName = emittedBaseName ?? sourceName
        self.arguments = arguments
        self.renderedName = renderedName
    }

    public var sourceInvocationName: String {
        FormalActionCall(name: sourceName, arguments: arguments).description
    }

    public var emittedInvocationName: String {
        FormalActionCall(name: emittedBaseName, arguments: arguments).description
    }
}

/// Resolved TLC directive kinds for checks selected from a rendered model.
public struct RenderedCheckSelection: Sendable, Equatable {
    public let intrinsicInvariantNames: [String]
    public let tlcInvariantNames: [String]
    public let tlcPropertyNames: [String]
    public let checkDeadlock: Bool

    init(configuration: TLCConfiguration) {
        intrinsicInvariantNames = configuration.intrinsicInvariants
        tlcInvariantNames = configuration.invariants + configuration.reachabilityProperties
        tlcPropertyNames = configuration.properties + configuration.refinements
        checkDeadlock = configuration.checkDeadlock
    }
}

/// The assembler's module and the failure operators it declared.
struct DirectModuleOutput {
    let source: TLAModuleSource
    let evaluationFailureDeclarations: [String]
    let evaluationInvariant: String?
    let initialFailureAggregate: String?
    let initialFailureRecord: String?
    let actionFailures: [String: String]
    let orderedActionFailures: [String: [RenderedActionFailureSite]]
    var ordinaryInitialPredicates: [TLAExpressionSource] = []
    var selectedInitialPredicates: [TLAExpressionSource]?
    var specificationDefinitions: [RenderedSpecificationDefinition] = []
}

struct DirectModuleAction: Sendable {
    let guardDefinitions: [TLASpelling]
    let compiled: CompiledAction
    var sourceName: String { compiled.declaration.name }
    var renderedName: String { compiled.renderedName }
    let renderedParameters: [String]
    let renderedBody: TLAExpressionSource
    let calls: [RenderedAction]
    let symbolicInvocation: TLAExpressionSource?
}
