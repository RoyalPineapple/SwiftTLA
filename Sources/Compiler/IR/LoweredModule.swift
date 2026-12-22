import Foundation
import Crypto
import SwiftTLA

package struct CompiledGeneratedModelBinding: Sendable {
    package let fieldName: String
    package let value: CompiledStateQuery
    package let projected: Bool
    /// The type the value is checked against: the enum of an enum literal.
    package let expectedType: CompiledValueType?

    package init(fieldName: String, value: CompiledStateQuery, projected: Bool = false, expectedType: CompiledValueType? = nil) {
        self.fieldName = fieldName
        self.value = value
        self.projected = projected
        self.expectedType = expectedType
    }

    func map(_ transform: (IRExpr) throws -> IRExpr) rethrows -> Self {
        .init(fieldName: fieldName, value: try value.map(transform), projected: projected, expectedType: expectedType)
    }
}

package struct CompiledGeneratedModelRefinement: Sendable {
    package let id: PropertyID
    package let name: String
    package let target: String
    package let behavior: ModelBehavior
    package let state: [CompiledGeneratedModelBinding]

    func map(_ transform: (IRExpr) throws -> IRExpr) rethrows -> Self {
        try mapBindings { try $0.map(transform) }
    }

    func mapBindings(_ transform: (CompiledGeneratedModelBinding) throws -> CompiledGeneratedModelBinding) rethrows -> Self {
        .init(id: id, name: name, target: target, behavior: behavior,
            state: try state.map(transform))
    }
}

/// The declared names and constants of a module after its executable declarations are lowered.
struct CompiledModuleMetadata: Sendable {
    let name: String
    let constants: [ConstantDecl]
    let formalParameters: [FormalModuleParameter]
    let modelValueNames: Set<String>
    let extendsModules: [StandardModule]
    let symmetrySets: [SymmetrySet]
    let formalDefinitionCount: Int
    let recursiveFunctionCount: Int

    init(source: TLASpec, modelValueNames: Set<String>, reserving names: Set<String>) {
        self.modelValueNames = modelValueNames
        name = source.name
        var occupied = names.union(source.constants.map(\.name))
        constants = source.constants.map { constant in
            // shortcut: identity model-value names need a separate value-encoding rule.
            guard constant.value != .constant(constant.name) else { return constant }
            let stem = tlaDeclarationStem(constant.name)
            guard stem != constant.name || names.contains(stem) else { return constant }
            let name = StateExpr.freshBoundName(stem, avoiding: occupied)
            occupied.insert(name)
            return .init(name, constant.value)
        }
        formalParameters = source.formalParameters
        extendsModules = source.extendsModules
        symmetrySets = source.symmetrySets
        formalDefinitionCount = source.formalOperatorDefinitions.count
        recursiveFunctionCount = source.recursiveFuncs.count
    }
}

struct CompiledModule: Sendable {
    let metadata: CompiledModuleMetadata
    var layout: DeclTable
    var bindings: CompiledBindingTable
    let semantics: CompiledSemantics
    let generatedRefinements: [CompiledGeneratedModelRefinement]
    let requiredStandardModules: Set<StandardModule>
    /// The literal each closed initial value folded to, by variable name.
    let foldedInitializations: [String: TLAValue]
}

/// The validated program consumed by native generation and formal execution.
public struct LoweredModule: Sendable {
    public let identity: CompilationIdentity
    var moduleMetadata: CompiledModuleMetadata { module.metadata }
    package var layout: DeclTable { module.layout }
    package var semantics: CompiledSemantics { module.semantics }
    var bindings: CompiledBindingTable { module.bindings }
    var generatedRefinements: [CompiledGeneratedModelRefinement] { module.generatedRefinements }
    let module: CompiledModule
}
