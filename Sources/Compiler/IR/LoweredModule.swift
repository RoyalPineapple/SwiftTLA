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

/// Module metadata needed by renderers after executable declarations are lowered.
struct CompiledModuleMetadata: Sendable {
    var name: String
    let constants: [ConstantDecl]
    let formalParameters: [FormalModuleParameter]
    var modelValueNames: Set<String>
    let modelValueSymbols: [String: String]
    let extendsModules: [StandardModule]
    var imports: [String]
    let symmetrySets: [SymmetrySet]
    let formalDefinitionCount: Int
    let recursiveFunctionCount: Int
    /// The model's key type parameters: each is a `CONSTANT` set of keys. Set by the export.
    var typeParameters: [String] = []

    func constantNames(including additionalNames: [String]) -> [String] {
        let formalConstants = formalParameters.filter { $0.kind == .constant }.map(\.name)
        let symbols = modelValueNames.map { modelValueSymbols[$0] ?? $0 }
        return Set(constants.map(\.name) + formalConstants + additionalNames + typeParameters).union(symbols).sorted()
    }

    init(source: TLASpec, modelValueNames: Set<String>, reserving names: Set<String>,
        aliasingModelValues: Set<String>) {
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
        var symbols: [String: String] = [:]
        occupied.formUnion(modelValueNames)
        for name in aliasingModelValues.sorted() {
            let symbol = StateExpr.freshBoundName("\(name)__modelValue", avoiding: occupied)
            symbols[name] = symbol
            occupied.insert(symbol)
        }
        modelValueSymbols = symbols
        formalParameters = source.formalParameters
        extendsModules = source.extendsModules
        imports = source.imports.map(\.name)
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

/// Imported declarations and their provenance for the compiled module.
struct CompiledModuleImports: Sendable {
    let root: String
    let modules: [CompiledModule]
    let provenance: TLAModuleBundle.Provenance
}

/// The validated program consumed by native generation and formal execution.
public struct LoweredModule: Sendable {
    public let description: CompilationDescription
    public var identity: CompilationIdentity { description.identity }
    var moduleMetadata: CompiledModuleMetadata { module.metadata }
    var moduleImports: CompiledModuleImports {
        .init(root: module.metadata.name, modules: imports, provenance: provenance)
    }
    var requiredStandardModules: Set<StandardModule> { module.requiredStandardModules }
    package var layout: DeclTable { module.layout }
    package var semantics: CompiledSemantics { module.semantics }
    var bindings: CompiledBindingTable { module.bindings }
    var generatedRefinements: [CompiledGeneratedModelRefinement] { module.generatedRefinements }
    let module: CompiledModule
    let imports: [CompiledModule]
    let provenance: TLAModuleBundle.Provenance
}
