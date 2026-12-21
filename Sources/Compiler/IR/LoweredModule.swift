import Foundation
import Crypto
import SwiftTLA

/// The target comes from the abstract schema. Only the concrete query is rewritten.
package struct BoundRefinementVariable: Sendable {
    package let target: CompiledVariableLayout
    package private(set) var query: CompiledStateQuery

    fileprivate init(target: CompiledVariableLayout, query: CompiledStateQuery) {
        self.target = target
        self.query = query
    }

    func map(_ transform: (IRExpr) throws -> IRExpr) rethrows -> Self {
        try .init(target: target, query: query.map(transform))
    }
}

struct CompiledRefinement: Sendable {
    let id: PropertyID
    private(set) var name: String
    let instance: ModuleInstanceID
    let `operator`: RefinementDecl.Operator
    let abstract: LoweredModule
    let variableMappings: [BoundRefinementVariable]

    init(id: PropertyID, name: String, instance: ModuleInstanceID, operator: RefinementDecl.Operator,
         abstract: LoweredModule, bind: (CompiledVariableLayout) throws -> CompiledStateQuery) rethrows {
        self.id = id
        self.name = name
        self.instance = instance
        self.operator = `operator`
        self.abstract = abstract
        variableMappings = try abstract.layout.variables.map { try .init(target: $0, query: bind($0)) }
    }

    func named(_ name: String) -> Self {
        var result = self
        result.name = name
        return result
    }
}

package struct CompiledGeneratedModelBinding: Sendable {
    package let fieldName: String
    package let value: CompiledStateQuery
    package let projected: Bool
    /// The type the value is checked against: the enum of an enum literal passed with `to:`/`from:`.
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
    package let instanceName: String
    package let targetModelType: String
    package let destination: RefinementDestination
    package let behavior: ModelBehavior
    package let parameters: [CompiledGeneratedModelBinding]
    package let state: [CompiledGeneratedModelBinding]

    func map(_ transform: (IRExpr) throws -> IRExpr) rethrows -> Self {
        try mapBindings { try $0.map(transform) }
    }

    func mapBindings(_ transform: (CompiledGeneratedModelBinding) throws -> CompiledGeneratedModelBinding) rethrows -> Self {
        .init(id: id, name: name, instanceName: instanceName, targetModelType: targetModelType,
            destination: destination, behavior: behavior,
            parameters: try parameters.map(transform),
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
    let refinements: [CompiledRefinement]
    let generatedRefinements: [CompiledGeneratedModelRefinement]
    let requiredStandardModules: Set<StandardModule>
    let definitionsBeforeInstances: [Int]
    let definitionsAfterInstances: [Int]
    /// The literal each closed initial value folded to, by variable name.
    let foldedInitializations: [String: TLAValue]
}

/// The orderings and closures the export runs over numbered nodes. Each one runs an existing engine model;
/// nodes are numbered from one, and `successors[n - 1]` lists the targets of node `n`.
enum ExportGraph {
    /// The order a module declares its own definitions in, or the definitions it cannot order.
    struct DefinitionOrder: Equatable, Sendable {
        var beforeInstances: [Int] = []
        var afterInstances: [Int] = []
        /// The definitions of the first group that cannot be ordered, in declaration order. Empty when both
        /// groups are ordered.
        var unplaced: [Int] = []
    }

    /// Each definition after the definitions it depends on (`DependencyOrder`, once per group). The
    /// definitions that read an instance form the second group, declared after the instances, which may
    /// use every definition of the first. A definition of the first group that depends on one of the
    /// second can never be placed, so it waits for itself.
    static func definitionOrder(dependencies: [[Int]], readsInstance: [Bool]) throws -> DefinitionOrder {
        var result = DefinitionOrder()
        for second in [false, true] {
            let group = dependencies.indices.filter { readsInstance[$0] == second }.map { $0 + 1 }
            let positions = Dictionary(uniqueKeysWithValues: group.enumerated().map { ($1, $0 + 1) })
            let groupDependencies = group.enumerated().map { position, number in
                Set(dependencies[number - 1].compactMap { positions[$0] ?? (second ? nil : position + 1) }).sorted()
            }
            let ordering = try DependencyOrder.run(.init(dependencies: groupDependencies))
            guard ordering.order.count == group.count else {
                return .init(unplaced: group.indices.filter { ordering.rank[$0] == 0 }.map { group[$0] })
            }
            if second {
                result.afterInstances = ordering.order.map { group[$0 - 1] }
            } else {
                result.beforeInstances = ordering.order.map { group[$0 - 1] }
            }
        }
        return result
    }

    /// Which nodes the search with no goal (`ShortestTraceSearch`, goal 0) reaches from `initial`: one flag
    /// for each node.
    static func reached(successors: [[Int]], from initial: [Int]) throws -> [Bool] {
        try ShortestTraceSearch.run(.init(successors: successors, initial: initial)).level.map { $0 > 0 }
    }

    /// The modules the direct imports reach through import edges, the direct imports included.
    static func importClosure(directImports: [String], edges: [(importing: String, imported: String)]) throws
        -> Set<String> {
        let names = Set(directImports + edges.flatMap { [$0.importing, $0.imported] }).sorted()
        let numbers = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, $0 + 1) })
        let successors = names.map { name in edges.filter { $0.importing == name }.compactMap { numbers[$0.imported] } }
        let reached = try reached(successors: successors, from: directImports.compactMap { numbers[$0] })
        return Set(names.indices.filter { reached[$0] }.map { names[$0] })
    }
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
    var refinements: [CompiledRefinement] { module.refinements }
    var generatedRefinements: [CompiledGeneratedModelRefinement] { module.generatedRefinements }
    let module: CompiledModule
    let imports: [CompiledModule]
    let provenance: TLAModuleBundle.Provenance
}
