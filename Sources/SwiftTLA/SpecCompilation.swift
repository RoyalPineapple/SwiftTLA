import Foundation
import Crypto

func isFormalIdentifier(_ name: String) -> Bool {
    func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
    }

    guard let first = name.unicodeScalars.first, first == "_" || isLetter(first) else { return false }
    return name.unicodeScalars.dropFirst().allSatisfy {
        $0 == "_" || isLetter($0) || (48...57).contains($0.value)
    }
}

private let tlaReservedWords: Set<String> = [
    "ACTION", "ACTIONS", "ASSUME", "ASSUMPTION", "AXIOM", "BY", "CASE", "CHOOSE",
    "CONSTANT", "CONSTANTS", "COROLLARY", "DEF", "DEFINE", "DEFS", "DOMAIN", "ELSE",
    "ENABLED", "EXCEPT", "EXTENDS", "HAVE", "HIDE", "IF", "IN", "INSTANCE", "LAMBDA",
    "LEMMA", "LET", "LOCAL", "MODULE", "NEW", "OBVIOUS", "OMITTED", "ONLY", "OTHER",
    "PICK", "PROOF", "PROPOSITION", "PROVE", "QED", "RECURSIVE", "SF_", "STATE",
    "SUBSET", "SUFFICES", "TAKE", "TEMPORAL", "TEMPORALS", "THEN", "THEOREM", "UNCHANGED",
    "UNION", "USE", "VARIABLE", "VARIABLES", "WF_", "WITH", "WITNESS"
]

// Reserve these in allocations without restricting source names or raw values.
let tlaPredefinedIdentifierNames: Set<String> = ["TRUE", "FALSE", "BOOLEAN", "STRING"]

private let plusCalReservedWords: Set<String> = [
    "algorithm", "assert", "await", "begin", "call", "define", "do", "either", "else",
    "elsif", "end", "fair", "goto", "if", "macro", "or", "print", "procedure", "process",
    "return", "skip", "then", "variable", "variables", "when", "while", "with"
]

package func isTLADeclarationName(_ name: String) -> Bool {
    isFormalIdentifier(name) && tlaReservedWords.contains(name) == false
}

private func exactNameDiagnostic(_ declaration: String, _ request: String) -> CompilationDiagnostic {
    CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .binding,
        path: "declarations.\(declaration).tlaName", expected: "an unreserved, unique TLA+ identifier",
        actual: "Swift declaration '\(declaration)' requested '\(request)'",
        nextSafeAction: "Choose an available TLA+ identifier or omit tlaName for automatic allocation.")
}

// Record fields allow keywords, unlike declarations; lexer restrictions still apply.
func isTLARecordFieldName(_ name: String) -> Bool {
    guard isFormalIdentifier(name) else { return false }
    if name == "_" || name == "WF_" || name == "SF_" { return true }
    return !name.hasPrefix("WF_") && !name.hasPrefix("SF_")
        && name.utf8.contains { (65...90).contains($0) || (97...122).contains($0) }
}

// Escape lexer restrictions here without changing accepted source names.
func tlaDeclarationStem(_ name: String) -> String {
    if tlaReservedWords.contains(name) || name.hasPrefix("WF_") || name.hasPrefix("SF_") {
        return "_\(name)"
    }
    if name.utf8.contains(where: { (65...90).contains($0) || (97...122).contains($0) }) { return name }
    return "v\(name)"
}

func isPlusCalDeclarationName(_ name: String) -> Bool {
    isTLADeclarationName(name) && plusCalReservedWords.contains(name) == false
}

/// Identifies one canonical compiled specification.
public struct CompilationIdentity: Sendable, Hashable, CustomStringConvertible {
    public let value: String

    init(value: String) {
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
}

public struct ParameterDescription: Sendable, Equatable {
    public let name: String
    public let displayName: String
}

public struct VariableDescription: Sendable, Equatable {
    public let name: String
    public let displayName: String
    public let sourceOffset: Int?
}

public struct ActionDescription: Sendable, Equatable {
    public let name: String
    public let renderedName: String
    public let sourceOffset: Int?
}

public struct AlgorithmDescription: Sendable, Equatable {
    public let name: String
    public let displayName: String
}

public struct ProcedureDescription: Sendable, Equatable {
    public let algorithm: String
    public let name: String
    public let sourceOffset: Int?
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
}

public struct ModuleDescription: Sendable, Equatable {
    public let name: String
    public let owningRoot: String
    public let structuralPath: [String]
}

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

    fileprivate init(configuration: TLCConfiguration) {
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

struct DirectModuleAction: Sendable, Equatable {
    let guardDefinitions: [String]
    let sourceName: String
    let renderedName: String
    let renderedParameters: [String]
    let renderedBody: TLAExpressionSource
    let calls: [RenderedAction]
    let symbolicInvocation: TLAExpressionSource?
}

struct CompiledRefinement: Sendable {
    let id: PropertyID
    let name: String
    let instance: ModuleInstanceID
    let `operator`: RefinementDecl.Operator
    let abstract: CompiledSpecification
    let variableMappings: [CompiledStateQuery]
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

    func map(_ transform: (CompiledExpression) throws -> CompiledExpression) rethrows -> Self {
        .init(fieldName: fieldName, value: try value.map(transform), projected: projected, expectedType: expectedType)
    }
}

package struct CompiledGeneratedModelRefinement: Sendable {
    package let id: PropertyID
    package let name: String
    package let instanceName: String
    package let targetModelType: String
    package let behavior: ModelBehavior
    package let parameters: [CompiledGeneratedModelBinding]
    package let state: [CompiledGeneratedModelBinding]

    func map(_ transform: (CompiledExpression) throws -> CompiledExpression) rethrows -> Self {
        try mapBindings { try $0.map(transform) }
    }

    func mapBindings(_ transform: (CompiledGeneratedModelBinding) throws -> CompiledGeneratedModelBinding) rethrows -> Self {
        .init(id: id, name: name, instanceName: instanceName, targetModelType: targetModelType,
            behavior: behavior,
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
    let orderedIntActionNames: Set<String>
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
        orderedIntActionNames = source.orderedIntActionNames
    }
}

fileprivate struct CompiledModule: Sendable {
    let metadata: CompiledModuleMetadata
    var layout: CompiledLayout
    var bindings: CompiledBindingTable
    let semantics: CompiledSemantics
    let refinements: [CompiledRefinement]
    let generatedRefinements: [CompiledGeneratedModelRefinement]
    let authoredAlgorithm: (plan: CompiledAuthoredPlusCalAlgorithmPlan, declarations: AuthoredPlusCalDeclarationOrder)?
    let requiredStandardModules: Set<StandardModule>
    let definitionsBeforeInstances: [Int]
    let definitionsAfterInstances: [Int]
    /// The literal each closed initial value folded to, by variable name.
    let foldedInitializations: [String: TLAValue]
    let preferredStart: [(field: String, value: CompiledValue)]?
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

    /// The functions of the PlusCal `define` section, callees first. A defined function stays when it does
    /// not reach itself and no function outside the section reaches it: everything reached in one or more
    /// calls from outside leaves (`ShortestTraceSearch`, goal 0). The section is then acyclic, and is
    /// written in post-order from each member in number order (`PostOrderClosure`).
    static func defineSection(callees: [[Int]], defined: Set<Int>) throws -> [Int] {
        guard !defined.isEmpty else { return [] }
        let nodes = callees.indices.map { $0 + 1 }
        let cycles = try CallCycles(successors: callees.map { $0.map { $0 - 1 } })
        let candidates = defined.sorted().filter { !cycles.recursive.contains($0 - 1) }
        let outside = Set(nodes).subtracting(candidates).sorted()
        let calledFromOutside = try reached(successors: callees, from: outside.flatMap { callees[$0 - 1] })
        let section = candidates.filter { !calledFromOutside[$0 - 1] }
        let members = Set(section)
        let placement = try PostOrderClosure.run(.init(
            successors: nodes.map { members.contains($0) ? callees[$0 - 1].filter(members.contains) : [] },
            roots: section))
        precondition(placement.cycle.isEmpty, "A define section without self-reaching functions is acyclic")
        return placement.order
    }
}

/// Formal dependencies retain compiled declarations until the export boundary.
struct CompiledModuleImports: Sendable {
    fileprivate let root: String
    fileprivate let modules: [CompiledModule]
    fileprivate let provenance: TLAModuleBundle.Provenance

    private var dependencies: [TLAModuleBundle.ModuleDependency] {
        guard case .compiled(_, _, let dependencies) = provenance else {
            preconditionFailure("Compiler-owned imports require compiled provenance")
        }
        return dependencies
    }

    private func selectedNames(_ directImports: [String]) -> Set<String> {
        do {
            return try ExportGraph.importClosure(directImports: directImports,
                edges: dependencies.map { ($0.importingModule, $0.importedModule) })
        } catch {
            preconditionFailure("The import closure search failed on a numbered graph: \(error)")
        }
    }

    /// The modules that a replacement configures, in the root or in any import.
    var configuredModuleNames: Set<String> {
        Set(modules.flatMap { $0.semantics.formalModuleReplacements.map(\.moduleName) })
    }

    /// The imported module whose own text declares the operator with this exported name.
    func module(declaring name: String) -> String? {
        modules.first { declares(name, in: $0) }?.metadata.name
    }

    /// Resolve a linked operator's nested qualifiers against the INSTANCE declarations of its imported modules.
    func nestedOperatorModules(declaring name: String, through qualifiers: ArraySlice<String>,
                               startingAt importName: String) -> [String]? {
        var path = [importName]
        var owner = importName
        for qualifier in qualifiers {
            guard let module = modules.first(where: { $0.metadata.name == owner }),
                  let instance = module.layout.moduleInstances.first(where: { $0.formalName == qualifier })
            else { return nil }
            owner = instance.moduleName
            path.append(owner)
        }
        guard let module = modules.first(where: { $0.metadata.name == owner }), declares(name, in: module)
        else { return nil }
        return path
    }

    private func declares(_ name: String, in module: CompiledModule) -> Bool {
        let operators = module.semantics.operators
        return operators.formalDefinitionIDs.prefix(module.metadata.formalDefinitionCount)
            .contains { module.bindings.operatorName($0) == name }
            || operators.recursiveFunctionIDs.prefix(module.metadata.recursiveFunctionCount)
            .contains { module.bindings.operatorName($0) == name }
    }

    fileprivate func names(for directImports: [String], rootName: String,
        namespace: Bool, configured: Bool, reserving reservedNames: Set<String>) -> [String: String] {
        let selected = selectedNames(directImports)
        let needsNamespace = configured || modules.contains {
            selected.contains($0.metadata.name) && !$0.semantics.formalModuleReplacements.isEmpty
        }
        let standardNames = Set(StandardModule.allCases.map(\.rawValue))
        var occupied = Set(modules.map { $0.metadata.name }).union(standardNames).union(reservedNames)
        let formalRoot = StateExpr.freshBoundName(tlaDeclarationStem(rootName), avoiding: occupied)
        occupied.insert(formalRoot)
        var names = [root: formalRoot]
        for (offset, name) in selected.sorted().enumerated() {
            let preferred = needsNamespace && namespace ? "\(formalRoot)__Import\(offset)" : tlaDeclarationStem(name)
            let formalName = preferred == name && !standardNames.contains(name)
                ? name : StateExpr.freshBoundName(preferred, avoiding: occupied)
            occupied.insert(formalName)
            names[name] = formalName
        }
        return names
    }

    fileprivate func replacements(for directImports: [String], moduleNames: [String: String]) -> [TLCModuleReplacement] {
        let selected = selectedNames(directImports)
        return modules.filter { selected.contains($0.metadata.name) }.flatMap {
            $0.semantics.formalModuleReplacements.map { $0.configuration(moduleNames: moduleNames) }
        }
    }

    fileprivate func append(to result: inout RenderedModule, directImports: [String], moduleNames: [String: String],
                            rootName: String, owningRoot: String, structuralPath: [String]) throws {
        guard case .compiled(_, let ownership, _) = provenance else {
            preconditionFailure("Compiler-owned imports require compiled provenance")
        }
        let selected = selectedNames(directImports)
        for module in modules where selected.contains(module.metadata.name) {
            let rendered = try module.metadata.renderImportedModule(module, moduleNames: moduleNames)
            result.imports.append(.init(name: moduleNames[module.metadata.name] ?? module.metadata.name,
                tla: rendered.renderedModuleSource))
        }
        result.importedOwnership += ownership.filter { selected.contains($0.moduleName) }.map {
            .init(moduleName: moduleNames[$0.moduleName] ?? $0.moduleName, owningRoot: owningRoot,
                structuralPath: structuralPath + $0.structuralPath)
        }
        result.dependencies += dependencies.filter {
            selected.contains($0.importingModule)
                || ($0.importingModule == root && directImports.contains($0.importedModule))
        }.map {
            .init(importingModule: $0.importingModule == root ? rootName : moduleNames[$0.importingModule] ?? $0.importingModule,
                importedModule: moduleNames[$0.importedModule] ?? $0.importedModule,
                structuralPath: structuralPath + $0.structuralPath)
        }
    }
}

/// The validated program consumed by native generation, formal execution, and rendering.
public struct CompiledSpecification: Sendable {
    public let description: CompilationDescription
    public var identity: CompilationIdentity { description.identity }
    var moduleMetadata: CompiledModuleMetadata { module.metadata }
    var moduleImports: CompiledModuleImports {
        .init(root: module.metadata.name, modules: imports, provenance: provenance)
    }
    var requiredStandardModules: Set<StandardModule> { module.requiredStandardModules }
    package var layout: CompiledLayout { module.layout }
    package var semantics: CompiledSemantics { module.semantics }
    var bindings: CompiledBindingTable { module.bindings }
    var refinements: [CompiledRefinement] { module.refinements }
    var generatedRefinements: [CompiledGeneratedModelRefinement] { module.generatedRefinements }
    var authoredAlgorithm: CompiledAuthoredPlusCalAlgorithmPlan? { module.authoredAlgorithm?.plan }
    /// The module's own definitions that the author placed in the PlusCal `define` section.
    var plusCalDefineOperators: Set<OperatorID> {
        guard let order = module.authoredAlgorithm?.declarations else { return [] }
        let definitions = semantics.operators.formalDefinitionIDs.prefix(moduleMetadata.formalDefinitionCount)
        return Set(order.define.compactMap { reference -> OperatorID? in
            guard case .definition(let index) = reference, definitions.indices.contains(index) else { return nil }
            return definitions[index]
        })
    }
    /// The authored State's default start, each field's closed expression folded by the lowerer.
    package var preferredStart: [(field: String, value: CompiledValue)]? { module.preferredStart }
    fileprivate let module: CompiledModule
    fileprivate let imports: [CompiledModule]
    fileprivate let provenance: TLAModuleBundle.Provenance
}

/// Verification output rendered once and reusable by exporters and TLC checks.
public struct RenderedSpecification: Sendable {
    /// The concrete machine owns the selection even when linked refinements give the bundle a new identity.
    package internal(set) var compiledValidation: (name: String, model: CompilationIdentity)?
    /// Each selected one-send contract owns a separate, one-step TLC check.
    public private(set) var publicActionChecks: [RenderedPublicActionCheck] = []
    private let actionFailureOperators: [String: String]
    private let orderedActionFailures: [String: [RenderedActionFailureSite]]
    private let root: FramedModuleBundle
    public var tlaBundle: TLAModuleBundle { root.bundle }
    fileprivate let configuration: TLCConfiguration
    private let constantValues: [ConstantDecl]
    private let parameterNames: Set<String>
    private let configurationNamespaceSources: [String]
    private let configurationDefinitionNames: Set<String>
    /// Model-value aliases used by configured operators, absent from the refinement template.
    private let configurationModelValueSymbols: [String: String]
    private let refinementModule: FramedModuleBundle
    private let initialEvaluationFailure: String?
    private let initialEvaluationFailureRecord: String?
    public let actions: [RenderedAction]
    private let renderedPlusCalModule: Result<FramedModuleBundle, CompilationDiagnostic>?
    private let renderedPlusCalProfiles: [String: Result<FramedModuleBundle, CompilationDiagnostic>]
    private let plusCalInitialSelection: PlusCalInitialSelectionNames?
    fileprivate let fairnessProfileOperators: [String: String]
    package let temporalObligations: [String: [_RenderedTemporalObligation]]

    private init(root tlaModule: FramedModuleBundle, configuration: TLCConfiguration, constantValues: [ConstantDecl],
                 parameterNames: Set<String>, configurationNamespaceSources: [String]? = nil,
                 configurationDefinitionNames: Set<String> = [],
                 configurationModelValueSymbols: [String: String] = [:],
                 refinementModule: FramedModuleBundle? = nil,
                 initialEvaluationFailure: String? = nil, initialEvaluationFailureRecord: String? = nil,
                 actionFailureOperators: [String: String] = [:], orderedActionFailures: [String: [RenderedActionFailureSite]] = [:],
                 actions: [RenderedAction],
                 renderedPlusCalModule: Result<FramedModuleBundle, CompilationDiagnostic>?,
                 renderedPlusCalProfiles: [String: Result<FramedModuleBundle, CompilationDiagnostic>] = [:],
                 plusCalInitialSelection: PlusCalInitialSelectionNames? = nil,
                 fairnessProfileOperators: [String: String] = [:],
                 temporalObligations: [String: [_RenderedTemporalObligation]] = [:]) throws {
        let tlaBundle = tlaModule.bundle
        var constantValues = constantValues
        let knownNames = Set(constantValues.map(\.name)).union(configurationModelValueSymbols.values)
        for case .constant(let name, .constant(let value)) in configuration.declarations
            where !knownNames.contains(name) {
            constantValues.append(.init(name, .constant(value)))
        }
        var declarations = configuration.declarations
        var configuredDefinitions: [String] = []
        var mathematicalDefinitions: [String] = []
        var prefix = "__SwiftTLAParameter"
        // Runtime configuration values are data, not a declaration namespace.
        var namespaceSources: [String]
        if let configurationNamespaceSources {
            namespaceSources = configurationNamespaceSources
        } else {
            namespaceSources = tlaBundle.files.map(\.tla)
            if case .success(let module)? = renderedPlusCalModule { namespaceSources += module.bundle.files.map(\.tla) }
            for result in renderedPlusCalProfiles.values {
                if case .success(let module) = result { namespaceSources += module.bundle.files.map(\.tla) }
            }
        }
        let sources = namespaceSources + (refinementModule?.bundle.files.map(\.tla) ?? []) + constantValues.map(\.name)
        while sources.contains(where: { $0.contains(prefix) }) { prefix += "_" }
        var configuredSymbols = configurationModelValueSymbols
        var modelValueNames = configuredSymbols
        for binding in constantValues.sorted(by: { $0.name < $1.name }) {
            if case .constant(let value) = binding.value, modelValueNames[value] == nil {
                modelValueNames[value] = binding.name
            }
        }
        var newSymbols: [String] = []
        for (index, constant) in constantValues.enumerated() {
            let configuredValue: String?
            if tlaBundle.usesConfiguredInt64, parameterNames.contains(constant.name),
               case .int(let integer) = constant.value {
                configuredValue = ConfiguredInt64.literal(integer)
            } else {
                configuredValue = nil
            }
            guard configuredValue != nil || !constant.value.isTLCConfigurationLiteral else { continue }
            let assignment = TLCDeclaration.constant(constant.name, constant.value)
            guard let position = declarations.firstIndex(of: assignment) else { continue }
            let definition = "\(prefix)\(index)"
            // CFG literals may contain bare model values. An operator in the module needs a name for each one.
            let values = CompiledValue.modelValueNames(in: [CompiledValue(formal: constant.value)])
            for value in values.sorted() where modelValueNames[value] == nil {
                let symbol = "\(prefix)ModelValue\(configuredSymbols.count)"
                configuredSymbols[value] = symbol
                modelValueNames[value] = symbol
                newSymbols.append(symbol)
                declarations.append(.constant(symbol, .constant(value)))
            }
            let mathematicalValue = Self.renamingModelValues(constant.value, names: modelValueNames).description
            configuredDefinitions.append("\(definition) == \(configuredValue ?? mathematicalValue)")
            mathematicalDefinitions.append("\(definition) == \(mathematicalValue)")
            declarations[position] = .replacement(constant.name, module: nil, target: definition)
        }
        let configuration = TLCConfiguration(behavior: configuration.behavior,
            specificationName: configuration.specificationName, assumptionsOnly: configuration.assumptionsOnly,
            declarations: declarations, checkDeadlock: configuration.checkDeadlock,
            intrinsicInvariants: configuration.intrinsicInvariants,
            invariants: configuration.invariants, reachabilityProperties: configuration.reachabilityProperties,
            properties: configuration.properties, refinements: configuration.refinements, initialAndNextRefinements: configuration.initialAndNextRefinements,
            symmetry: configuration.symmetry, derivedSymmetry: configuration.derivedSymmetry,
            viewOperators: configuration.viewOperators, view: configuration.view,
            postconditionOperators: configuration.postconditionOperators, postcondition: configuration.postcondition)
        func configured(_ module: FramedModuleBundle, using moduleConfiguration: TLCConfiguration) throws -> FramedModuleBundle {
            let definitions = module.bundle.usesConfiguredInt64 ? configuredDefinitions : mathematicalDefinitions
            guard !definitions.isEmpty else {
                if module.bundle.root.cfg != nil { return module }
                return module.configured(try moduleConfiguration.render(usesSymmetryReduction: false))
            }
            let constants = newSymbols.isEmpty ? [] : [TLAModuleSource.names(.constants, newSymbols)]
            return module.appending(constants + definitions, cfg: try moduleConfiguration.render(usesSymmetryReduction: false))
        }
        let plusCalConfiguration = try Self.selectingPlusCalChecks(
            Set(configuration.invariants + configuration.reachabilityProperties + configuration.properties + configuration.refinements),
            checkDeadlock: configuration.checkDeadlock, configuration: configuration,
            profileOperators: fairnessProfileOperators, initialSelection: plusCalInitialSelection)
        func configuredResult(_ result: Result<FramedModuleBundle, CompilationDiagnostic>) throws
            -> Result<FramedModuleBundle, CompilationDiagnostic> {
            switch result {
            case .success(let module): return .success(try configured(module, using: plusCalConfiguration))
            case .failure(let diagnostic): return .failure(diagnostic)
            }
        }
        root = try configured(tlaModule, using: configuration)
        self.configuration = configuration
        self.constantValues = constantValues
        self.parameterNames = parameterNames
        self.configurationNamespaceSources = namespaceSources
        self.configurationDefinitionNames = configurationDefinitionNames.union(
            constantValues.indices.map { "\(prefix)\($0)" }).union(newSymbols)
        self.configurationModelValueSymbols = configuredSymbols
        self.refinementModule = refinementModule ?? tlaModule
        self.actionFailureOperators = actionFailureOperators
        self.orderedActionFailures = orderedActionFailures
        self.initialEvaluationFailure = initialEvaluationFailure
        self.initialEvaluationFailureRecord = initialEvaluationFailureRecord
        self.actions = actions
        self.renderedPlusCalModule = try renderedPlusCalModule.map(configuredResult)
        self.renderedPlusCalProfiles = try renderedPlusCalProfiles.mapValues(configuredResult)
        self.plusCalInitialSelection = plusCalInitialSelection
        self.fairnessProfileOperators = fairnessProfileOperators
        self.temporalObligations = temporalObligations.mapValues { obligations in
            obligations.sorted {
                ($0.initialCondition, $0.property) < ($1.initialCondition, $1.property)
            }
        }
    }

    /// The rendered program's artifacts; this does not compile or interpret a model.
    package init(_generatedModule source: TLAModuleSource, compilationIdentity: String,
                 declarations: [TLCDeclaration], _generatedConstants: [ConstantDecl], checkDeadlock: Bool, _generatedIntegerBitWidth: Int,
                 _generatedIntrinsicInvariants: [String],
                 invariants: [String], reachabilityProperties: [String], properties: [String], refinements: [String],
                 symmetry: [String], _derivedSymmetry: String? = nil, viewOperators: [String] = [],
                 postconditionOperators: [String] = [], actions: [RenderedAction], _generatedPlusCal: Result<TLAModuleSource, CompilationDiagnostic>? = nil,
                 _generatedPlusCalProfiles: [String: Result<TLAModuleSource, CompilationDiagnostic>] = [:],
                 _generatedPlusCalInitialSelection: PlusCalInitialSelectionNames? = nil,
                 _assumptionsOnly: Bool = false, _behaviorSpecificationName: String = "Spec",
                 _generatedParameters: [(name: String, value: TLAValue)] = [],
                 _generatedImports: [(name: String, source: String, structuralPath: [String])] = [],
                 _generatedDependencies: [(importingModule: String, importedModule: String, structuralPath: [String])] = [],
                 _generatedFairnessProfileOperators: [String: String] = [:],
                 _generatedInitialEvaluationFailure: String? = nil,
                 _generatedInitialEvaluationFailureRecord: String? = nil,
                 _generatedActionFailureOperators: [String: String] = [:],
                 _generatedOrderedActionFailures: [String: [(predicate: String, operation: String?, operands: String?)]] = [:],
                 _generatedTemporalObligations: [String: [_RenderedTemporalObligation]] = [:]) throws {
        guard _generatedIntegerBitWidth == Int.bitWidth else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                path: "generatedIntegerBitWidth", expected: "target Int width \(Int.bitWidth)",
                actual: "generated Int width \(_generatedIntegerBitWidth)",
                nextSafeAction: "Regenerate the model for the target architecture.")
        }
        let declarations = declarations + _generatedParameters.map { .constant($0.name, $0.value) }
        if _assumptionsOnly && (checkDeadlock || !invariants.isEmpty || !reachabilityProperties.isEmpty
            || !properties.isEmpty || !refinements.isEmpty || !symmetry.isEmpty || !actions.isEmpty) {
            throw CompilationDiagnostic(code: .unknownReference, stage: .rendering,
                path: "assumption-only export", expected: "assumptions without state-machine checks",
                actual: "state-machine selection", nextSafeAction: "Remove state checks from this state-free model.")
        }
        let configuration = TLCConfiguration(specificationName: _behaviorSpecificationName, assumptionsOnly: _assumptionsOnly,
            declarations: declarations, checkDeadlock: checkDeadlock,
            intrinsicInvariants: _generatedIntrinsicInvariants,
            invariants: invariants, reachabilityProperties: reachabilityProperties, properties: properties, refinements: refinements,
            symmetry: symmetry, derivedSymmetry: _derivedSymmetry, viewOperators: viewOperators,
            postconditionOperators: postconditionOperators)
        let name = source.name
        // Render the CFG only after nonliteral constants have become module operators.
        let module = FramedModuleBundle(source: source, cfg: nil,
            imports: _generatedImports.map { .init(name: $0.name, tla: $0.source) }, provenance: .compiled(
                identity: .init(value: compilationIdentity),
                ownership: [.init(moduleName: name, owningRoot: name, structuralPath: [])]
                    + _generatedImports.map { .init(moduleName: $0.name, owningRoot: name, structuralPath: $0.structuralPath) },
                dependencies: _generatedDependencies.map {
                    .init(importingModule: $0.importingModule, importedModule: $0.importedModule, structuralPath: $0.structuralPath)
                }))
        try module.bundle.validateDeclaredClosure()
        func configuredPlusCal(_ result: Result<TLAModuleSource, CompilationDiagnostic>) throws
            -> Result<FramedModuleBundle, CompilationDiagnostic> {
            switch result {
            case .failure(let diagnostic): return .failure(diagnostic)
            case .success(let source):
                let authored = FramedModuleBundle(source: source, cfg: nil,
                    imports: module.bundle.imports, provenance: module.bundle.provenance)
                try authored.bundle.validateDeclaredClosure()
                return .success(authored)
            }
        }
        let plusCal = try _generatedPlusCal.map(configuredPlusCal)
        let plusCalProfiles = try _generatedPlusCalProfiles.mapValues(configuredPlusCal)
        try self.init(root: module, configuration: configuration,
            constantValues: _generatedConstants + _generatedParameters.map { .init($0.name, $0.value) },
            parameterNames: Set(_generatedParameters.map(\.name)),
            initialEvaluationFailure: _generatedInitialEvaluationFailure,
            initialEvaluationFailureRecord: _generatedInitialEvaluationFailureRecord,
            actionFailureOperators: _generatedActionFailureOperators,
            orderedActionFailures: _generatedOrderedActionFailures.mapValues { sites in
                sites.map { RenderedActionFailureSite(predicate: $0.predicate, operation: $0.operation, operands: $0.operands) }
            },
            actions: actions, renderedPlusCalModule: plusCal,
            renderedPlusCalProfiles: plusCalProfiles,
            plusCalInitialSelection: _generatedPlusCalInitialSelection,
            fairnessProfileOperators: _generatedFairnessProfileOperators,
            temporalObligations: _generatedTemporalObligations)
    }

    static func renamingModelValues(_ value: TLAValue, names: [String: String]) -> TLAValue {
        guard !names.isEmpty else { return value }
        switch value {
        case .constant(let name): return .constant(names[name] ?? name)
        case .set(let values): return .set(Set(values.map { renamingModelValues($0, names: names) }))
        case .tuple(let values): return .tuple(values.map { renamingModelValues($0, names: names) })
        case .record(let record): return .record(.init(record.fields.map {
            .init($0.name, renamingModelValues($0.value, names: names))
        }))
        case .function(let values): return .function(Dictionary(uniqueKeysWithValues: values.map {
            (renamingModelValues($0.key, names: names), renamingModelValues($0.value, names: names))
        }))
        case .int, .bool, .string: return value
        }
    }

    package func linkingGeneratedRefinement(_ name: String, instance: String, target renderedTarget: Self,
        behavior: ModelBehavior, parameters: [(String, String)], state stateBindings: [(String, String)]) throws -> Self {
        try linkingRefinement(name, instance: instance, target: renderedTarget, behavior: behavior,
            parameters: parameters.map { ($0.0, .text($0.1)) }, state: stateBindings.map { ($0.0, .text($0.1)) })
    }

    func linkingRefinement(_ name: String, instance: String, target renderedTarget: Self, behavior: ModelBehavior,
                           parameters: [(String, TLAExpressionSource)], state stateBindings: [(String, TLAExpressionSource)]) throws -> Self {
        guard !configuration.assumptionsOnly, isTLADeclarationName(name), isTLADeclarationName(instance),
              !checkNames.contains(name), name != instance else {
            throw CompilationDiagnostic(code: .duplicateRefinement, stage: .rendering,
                path: "refinements.\(name)", expected: "distinct formal refinement and instance names",
                actual: "\(instance), \(name)", nextSafeAction: "Use distinct bound identities in #spec.")
        }
        let state = try stateBindings.map { ($0.0, try $0.1.refinementOperand()) }
        var bindings = parameters
        // INSTANCE substitutions are authored mathematical TLA expressions, including integer literals.
        let target = try renderedTarget.refinementModule.checkingView().bundle
        guard case .compiled(let targetIdentity, let targetOwnership, let targetDependencies) = target.provenance else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                path: "refinements.\(name).abstract", expected: "a generated compiled abstract model",
                actual: "external formal input", nextSafeAction: "Use a generated model as the refinement target.")
        }
        let boundNames = Set((parameters + state).map { $0.0 })
        guard boundNames.count == parameters.count + state.count else {
            throw CompilationDiagnostic(code: .duplicateRefinementMapping, stage: .rendering,
                path: "refinements.\(name).mappings", expected: "one binding per target",
                actual: "duplicate target", nextSafeAction: "Supply each mapped target once.")
        }
        let abstractConstants = renderedTarget.constantValues.filter { !boundNames.contains($0.name) }
        var rootConstants = constantValues
        var declarations = configuration.declarations
        var constantNames: [String] = []
        var occupiedSources = configurationNamespaceSources + refinementModule.bundle.files.map(\.tla)
            + configurationDefinitionNames.sorted() + rootConstants.map(\.name)
        // shortcut: module-operator replacements still need separate import forwarding.
        for constant in abstractConstants {
            let symbol: String
            // Equality in one configuration cannot make a parameter a closed constant.
            if let existing = rootConstants.first(where: {
                !parameterNames.contains($0.name) && $0.value == constant.value
            }) {
                symbol = existing.name
            } else {
                var fresh = constant.name
                while fresh == name || occupiedSources.contains(where: { $0.contains(fresh) }) { fresh += "_" }
                symbol = fresh
                declarations.append(.constant(symbol, constant.value))
                occupiedSources.append(contentsOf: [symbol, constant.value.description])
                rootConstants.append(.init(symbol, constant.value))
                constantNames.append(symbol)
            }
            bindings.append((constant.name, .reference(symbol)))
        }
        let targetVariables = renderedTarget.refinementModule.source.variableNames
        let selected = TLCConfiguration(behavior: configuration.behavior,
            specificationName: configuration.specificationName, assumptionsOnly: configuration.assumptionsOnly,
            declarations: declarations, checkDeadlock: configuration.checkDeadlock,
            intrinsicInvariants: configuration.intrinsicInvariants,
            invariants: configuration.invariants, reachabilityProperties: configuration.reachabilityProperties,
            properties: configuration.properties, refinements: configuration.refinements + [name],
            initialAndNextRefinements: behavior == .initialAndNext
                ? configuration.initialAndNextRefinements.union([name]) : configuration.initialAndNextRefinements,
            symmetry: configuration.symmetry, derivedSymmetry: configuration.derivedSymmetry,
            viewOperators: configuration.viewOperators, view: configuration.view,
            postconditionOperators: configuration.postconditionOperators,
            postcondition: configuration.postcondition)
        let substitutions = try (state + bindings.map { ($0.0, try $0.1.refinementOperand()) }).sorted { $0.0 < $1.0 }
        var linkedInstance = instance
        var declaration = try TLAModuleSource.Section.instance(linkedInstance, of: target.root.name, bindings: substitutions)
        while linkedInstance == name || (occupiedSources.contains(where: { $0.contains(linkedInstance) })
            && !refinementModule.source.containsInstance(declaration)) {
            linkedInstance += "_"
            declaration = try .instance(linkedInstance, of: target.root.name, bindings: substitutions)
        }
        var additions: [TLAModuleSource.Section] = []
        if !constantNames.isEmpty { additions.append(TLAModuleSource.nameSection(.constants, constantNames.sorted())) }
        if !refinementModule.source.containsInstance(declaration) { additions.append(declaration) }
        if behavior == .specification {
            additions.append(try declaration.forwarding(renderedTarget.configuration.specificationName, as: name, through: linkedInstance))
        } else {
            additions.append(try declaration.initialAndNextRefinement(name, through: linkedInstance,
                targetVariables: targetVariables, bindings: Dictionary(uniqueKeysWithValues: state)))
        }
        let definitions = additions.map { $0.text + "\n" }.joined()
        func linked(_ original: FramedModuleBundle) throws -> FramedModuleBundle {
            let viewed = try original.checkingView()
            let source = viewed.bundle
            guard case .compiled(let rootIdentity, let rootOwnership, let rootDependencies) = source.provenance else {
                throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                    path: "refinements.\(name).source", expected: "a complete generated concrete module",
                    actual: "an incomplete or external module", nextSafeAction: "Render the generated concrete model first.")
            }
            var imports = source.imports
            for file in [target.root] + target.imports {
                if let existing = imports.first(where: { $0.name == file.name }) {
                    // ponytail: distinct sources with one module name need compiler-assigned import namespaces.
                    guard existing.tla == file.tla else { throw TLAModuleBundleIntegrityError.duplicateModule(file.name) }
                } else {
                    imports.append(.init(name: file.name, tla: file.tla))
                }
            }
            let identityInput = rootIdentity.value + ":" + targetIdentity.value + ":" + definitions
            let identity = CompilationIdentity(value: SHA256.hash(data: Data(identityInput.utf8))
                .map { String(format: "%02x", $0) }.joined())
            let path = [linkedInstance]
            let ownership = rootOwnership + targetOwnership.map {
                TLAModuleBundle.OwnershipEntry(moduleName: $0.moduleName,
                    owningRoot: source.root.name, structuralPath: path + $0.structuralPath)
            }.filter { !rootOwnership.contains($0) }
            let linkedDependencies = [TLAModuleBundle.ModuleDependency(
                importingModule: source.root.name, importedModule: target.root.name, structuralPath: path)]
                + targetDependencies.map {
                    TLAModuleBundle.ModuleDependency(importingModule: $0.importingModule, importedModule: $0.importedModule,
                        structuralPath: path + $0.structuralPath)
                }
            let dependencies = rootDependencies + linkedDependencies.filter { !rootDependencies.contains($0) }
            let module = FramedModuleBundle(source: viewed.source.appending(sections: additions),
                cfg: nil, imports: imports,
                provenance: .compiled(identity: identity, ownership: ownership, dependencies: dependencies))
            try module.bundle.validateDeclaredClosure()
            return module
        }
        func linkedResult(_ result: Result<FramedModuleBundle, CompilationDiagnostic>) throws
            -> Result<FramedModuleBundle, CompilationDiagnostic> {
            switch result {
            case .success(let bundle):
                return .success(try linked(bundle))
            case .failure(let diagnostic): return .failure(diagnostic)
            }
        }
        let template = try linked(refinementModule)
        return try Self(root: linked(root), configuration: selected, constantValues: rootConstants,
            parameterNames: parameterNames,
            configurationNamespaceSources: configurationNamespaceSources,
            configurationDefinitionNames: configurationDefinitionNames,
            configurationModelValueSymbols: configurationModelValueSymbols,
            refinementModule: template,
            initialEvaluationFailure: initialEvaluationFailure,
            initialEvaluationFailureRecord: initialEvaluationFailureRecord, actionFailureOperators: actionFailureOperators,
            orderedActionFailures: orderedActionFailures, actions: actions,
            renderedPlusCalModule: renderedPlusCalModule.map(linkedResult),
            renderedPlusCalProfiles: renderedPlusCalProfiles.mapValues(linkedResult),
            plusCalInitialSelection: plusCalInitialSelection,
            fairnessProfileOperators: fairnessProfileOperators, temporalObligations: temporalObligations)
    }

    public func tlaBundle(
        symmetryReduction: SymmetryReduction
    ) throws -> TLAModuleBundle {
        let usesSymmetryReduction = try configuration.usesSupportedSymmetryReduction(symmetryReduction)
        return TLAModuleBundle(
            root: .init(
                name: tlaBundle.root.name,
                tla: tlaBundle.root.tla,
                cfg: try configuration.render(usesSymmetryReduction: usesSymmetryReduction)
            ),
            imports: tlaBundle.imports,
            provenance: tlaBundle.provenance
        )
    }

    public var invariantNames: Set<String> { Set(configuration.invariants) }
    public var intrinsicInvariantNames: Set<String> { Set(configuration.intrinsicInvariants) }
    public var reachabilityNames: Set<String> { Set(configuration.reachabilityProperties) }
    public var temporalNames: Set<String> { Set(configuration.properties) }
    public var refinementNames: Set<String> { Set(configuration.refinements) }
    public var checkNames: Set<String> { Set(configuration.invariants + configuration.reachabilityProperties + configuration.properties + configuration.refinements) }
    public var checksDeadlock: Bool { configuration.checkDeadlock }
    public var postconditionName: String? { configuration.postcondition }
    public var isAssumptionsOnly: Bool { configuration.assumptionsOnly }
    public var behavior: ModelBehavior { configuration.behavior }

    private func publicActionCheck(_ contract: FormalPublicActionContract, index: Int) throws -> RenderedPublicActionCheck {
        guard initialEvaluationFailure == nil else {
            throw FormalPublicActionContract.unsupported(contract.name, "initializer failures require a selected-start failure check")
        }
        let call = contract.action
        guard actions.contains(where: { $0.emittedBaseName == call.name && $0.arguments == call.arguments }),
              case .compiled(let identity, let ownership, let dependencies) = tlaBundle.provenance else {
            throw FormalPublicActionContract.unsupported(contract.name, "no configured formal action for \(call)")
        }
        var values = configurationModelValueSymbols
        for constant in constantValues.sorted(by: { $0.name < $1.name }) {
            if case .constant(let symbol) = constant.value, values[symbol] == nil { values[symbol] = constant.name }
        }
        let arguments = call.arguments.map { Self.renamingModelValues($0, names: values) }
        let action = formalActionCall(named: call.name, arguments: arguments)
        let failure = actionFailureOperators[call.name].map { formalActionCall(named: $0, arguments: arguments) } ?? "FALSE"
        let usesConfiguredInt64 = tlaBundle.usesConfiguredInt64
        func matches(_ state: TLAStateProjection) -> String {
            state.entries.map { entry in
                let value: String
                if usesConfiguredInt64, case .int(let integer) = entry.value {
                    value = ConfiguredInt64.literal(integer)
                } else {
                    value = Self.renamingModelValues(entry.value, names: values).description
                }
                return "\(entry.token) = \(value)"
            }.reduce("TRUE") { "\($0) /\\ \($1)" }
        }
        let base = tlaBundle.root.name
        var prefix = base + "__Expect\(index)"
        while tlaBundle.files.contains(where: { $0.name == prefix || $0.tla.contains(prefix) }) { prefix += "_" }
        let phase = prefix + "Sent"
        let invariant = prefix + "Outcome"
        let cardinality = prefix + "Cardinality"
        let expected = contract.target.map(matches) ?? "FALSE"
        // The phase separates even a genuine self-loop from its start. With an enabled
        // dispatch at every start, two distinct full states imply exactly one of each.
        let observation: String
        let overflowDeclaration: [String]
        if contract.overflow != nil, actionFailureOperators[call.name] == nil, orderedActionFailures[call.name]?.isEmpty == true {
            observation = "FALSE"
            overflowDeclaration = []
        } else if let overflow = contract.overflow {
            guard actionFailureOperators[call.name] != nil,
                  let sites = orderedActionFailures[call.name], !sites.isEmpty else {
                throw FormalPublicActionContract.unsupported(contract.name, "no ordered emitted overflow evidence for \(call)")
            }
            let operands = overflow.operands.map {
                usesConfiguredInt64 ? ConfiguredInt64.literal($0) : TLAValue.int($0).description
            }
            let tuple = "<<\(operands.joined(separator: ", "))>>"
            let firstFailureMatch = sites.reversed().reduce("FALSE") { later, site in
                let condition = formalActionCall(named: site.predicate, arguments: arguments)
                let matches: String
                if site.operation == overflow.operation.rawValue, let operands = site.operands {
                    matches = "\(formalActionCall(named: operands, arguments: arguments)) = \(tuple)"
                } else {
                    matches = "FALSE"
                }
                return "(IF \(condition) THEN \(matches) ELSE \(later))"
            }
            let match = prefix + "MatchesOverflow"
            overflowDeclaration = ["\(match) == \(firstFailureMatch)"]
            // Check the emitted action independently of its failure report.
            observation = "IF \(failure) THEN (\(match) /\\ ~ENABLED (\(action))) ELSE FALSE"
        } else {
            let initialCheck = contract.target == nil ? "TRUE" : "ENABLED (\(action))"
            observation = "~(\(failure)) /\\ \(initialCheck)"
            overflowDeclaration = []
        }
        let source = TLAModuleSource(name: prefix,
            headerComments: usesConfiguredInt64 ? [ConfiguredInt64.declaration] : [], extends: [base, "TLC"],
            body: ["VARIABLE \(phase)", "\(prefix)Init == (\(matches(contract.start))) /\\ Init /\\ \(phase) = FALSE"]
                + overflowDeclaration + [
                "\(prefix)Next == ~\(phase) /\\ \(action) /\\ \(phase)' = TRUE",
                "\(invariant) == IF \(phase) THEN (\(expected)) ELSE (\(observation))",
                "\(cardinality) == TLCGet(\"stats\").distinct = \(contract.target == nil ? 1 : 2)"])
        let cfg = try TLCConfiguration(start: .initialAndNext(initial: prefix + "Init", next: prefix + "Next"),
            declarations: configuration.declarations.filter(\.bindsConstant), checkDeadlock: false,
            invariants: [invariant], properties: [], symmetry: [], postcondition: cardinality)
            .render(usesSymmetryReduction: false)
        let bundle = TLAModuleBundle(root: .init(name: prefix, tla: source.text, cfg: cfg),
            imports: tlaBundle.files.map { .init(name: $0.name, tla: $0.tla) },
            provenance: .compiled(identity: identity,
                ownership: ownership + [.init(moduleName: prefix, owningRoot: prefix, structuralPath: [])],
                dependencies: dependencies + [.init(importingModule: prefix, importedModule: base, structuralPath: [])]))
        try bundle.validateDeclaredClosure()
        return .init(name: contract.name, bundle: bundle, invariant: invariant, postcondition: cardinality)
    }

    /// A zero-state TLC input for checking initial evaluation failure before graph exploration.
    public func initialEvaluationFailureBundle(capturingRecord: Bool = false) throws -> TLAModuleBundle? {
        guard let initialEvaluationFailure else { return nil }
        guard !capturingRecord || initialEvaluationFailureRecord != nil else { return nil }
        let base = tlaBundle.root.name
        var name = base + "__InitialFailureCheck"
        while tlaBundle.files.contains(where: { $0.name == name }) { name += "_" }
        var probeInit = name + "__ProbeInit"
        while tlaBundle.files.contains(where: { $0.tla.contains(probeInit) }) { probeInit += "_" }
        var probeNext = name + "__ProbeNext"
        while tlaBundle.files.contains(where: { $0.tla.contains(probeNext) }) { probeNext += "_" }
        var probeState = name + "__ProbeState"
        while tlaBundle.files.contains(where: { $0.tla.contains(probeState) }) { probeState += "_" }
        let record = capturingRecord
            ? (initialEvaluationFailureRecord.map { "PrintT(\($0)) /\\ " } ?? "")
            : ""
        let source = TLAModuleSource(name: name, extends: [base] + (capturingRecord ? ["TLC"] : []), body: [
            "VARIABLE \(probeState)",
            "ASSUME \(record)~\(initialEvaluationFailure)",
            "\(probeInit) == FALSE /\\ Init /\\ \(probeState) = 0",
            "\(probeNext) == FALSE /\\ \(probeState)' = \(probeState)"])
        let check = try TLCConfiguration(start: .initialAndNext(initial: probeInit, next: probeNext),
            declarations: configuration.declarations.filter(\.bindsConstant), checkDeadlock: false,
            invariants: [], properties: [], symmetry: []).render(usesSymmetryReduction: false)
        guard case .compiled(let identity, let ownership, let dependencies) = tlaBundle.provenance else {
            throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                path: "initial evaluation failure", expected: "compiled TLA+ provenance",
                actual: "external TLA+ provenance", nextSafeAction: "Render the compiled model first.")
        }
        let bundle = TLAModuleBundle(root: .init(name: name, tla: source.text, cfg: check),
            imports: tlaBundle.files.map { .init(name: $0.name, tla: $0.tla) },
            provenance: .compiled(identity: identity,
                ownership: ownership + [.init(moduleName: name, owningRoot: name, structuralPath: [])],
                dependencies: dependencies + [.init(importingModule: name, importedModule: base,
                    structuralPath: [])]))
        try bundle.validateDeclaredClosure()
        return bundle
    }

    public func temporalObligationBundles(checking name: String) throws -> [TLAModuleBundle]? {
        _ = try configuration.selecting([name], checkDeadlock: false)
        guard let obligations = temporalObligations[name], !obligations.isEmpty else { return nil }
        var prefix = "__SwiftTLAObligation"
        while tlaBundle.files.contains(where: { $0.tla.contains(prefix) }) { prefix += "_" }
        let behaviorName = prefix + "Behavior"
        let propertyName = prefix + "Property"
        let behavior = configuration.behavior == .specification ? configuration.specificationName : "Init"
        let cfg = try TLCConfiguration(
            start: configuration.behavior == .specification
                ? .specification(behaviorName) : .initialAndNext(initial: behaviorName, next: "Next"),
            declarations: configuration.declarations, checkDeadlock: false,
            invariants: [], properties: [propertyName], symmetry: []).render(usesSymmetryReduction: false)
        return try obligations.map { obligation in
            let selected = TLAExpressionSource.reference(behavior).infix(.and, obligation.conditionSource.parenthesized())
            let source = try root.source.appending(sections: [
                .definition(behaviorName, body: selected),
                .definition(propertyName, body: obligation.propertySource), .trivia([])])
            return FramedModuleBundle(source: source,
                cfg: cfg, imports: tlaBundle.imports, provenance: tlaBundle.provenance).bundle
        }
    }

    /// Converts model-owned check identities at the formal export boundary.
    public func selectingChecks<Property: Hashable & Sendable>(_ checks: ModelChecks<Property>, formalPropertyNames: [Property: String],
        behavior: ModelBehavior? = nil, symmetry: String? = nil, fairnessProfile: String? = nil,
        view: String? = nil, postcondition: String? = nil, publicActions: [FormalPublicActionContract] = []) throws -> Self {
        let names = try Set(checks.properties.map { property in
            guard let name = formalPropertyNames[property] else {
                throw CompilationDiagnostic(code: .unknownReference, stage: .rendering, path: "check selection",
                    expected: "a formal name for each selected property", actual: "missing property projection",
                    nextSafeAction: "Use the generated model's formal property names.")
            }
            return name
        })
        guard names.count == checks.properties.count else {
            throw CompilationDiagnostic(code: .unknownReference, stage: .rendering, path: "check selection",
                expected: "distinct formal names for selected properties", actual: "duplicate property projection",
                nextSafeAction: "Use the generated model's formal property names.")
        }
        let profileOperator: String?
        if let fairnessProfile {
            guard (behavior ?? configuration.behavior) == .specification,
                  let operatorName = fairnessProfileOperators[fairnessProfile] else {
                throw CompilationDiagnostic(code: .unsupportedFairnessProfile, stage: .rendering,
                    path: "fairnessProfile", expected: "a declared profile selected with specification behavior",
                    actual: fairnessProfile, nextSafeAction: "Select a profile declared by this model.")
            }
            profileOperator = operatorName
        } else {
            profileOperator = nil
        }
        let selected = try configuration.selecting(names, checkDeadlock: checks.checkDeadlock,
                behavior: behavior, specificationName: profileOperator)
            .selectingSymmetry(symmetry).selectingView(view).selectingPostcondition(postcondition)
        func bundle(_ original: FramedModuleBundle, using configuration: TLCConfiguration) throws -> FramedModuleBundle {
            original.configured(try configuration.render(usesSymmetryReduction: !configuration.symmetry.isEmpty))
        }
        func selectedBundle(_ original: Result<FramedModuleBundle, CompilationDiagnostic>,
                            using configuration: TLCConfiguration) throws -> Result<FramedModuleBundle, CompilationDiagnostic> {
            switch original {
            case .success(let value): return .success(try bundle(value, using: configuration))
            case .failure: return original
            }
        }
        let selectedPlusCal: Result<FramedModuleBundle, CompilationDiagnostic>?
        let plusCalConfiguration = try Self.selectingPlusCalChecks(names, checkDeadlock: checks.checkDeadlock,
            configuration: selected, profileOperators: fairnessProfileOperators, initialSelection: plusCalInitialSelection)
        if let fairnessProfile {
            if let profile = renderedPlusCalProfiles[fairnessProfile] {
                selectedPlusCal = try selectedBundle(profile, using: plusCalConfiguration)
            } else if renderedPlusCalModule != nil {
                selectedPlusCal = .failure(.init(code: .unsupportedFairnessProfile, stage: .rendering,
                    path: "plusCal.fairnessProfile", expected: "a compiled profile-specific PlusCal bundle",
                    actual: fairnessProfile, nextSafeAction: "Export through the generated model's typed configuration."))
            } else {
                selectedPlusCal = nil
            }
        } else {
            selectedPlusCal = try renderedPlusCalModule.map { try selectedBundle($0, using: plusCalConfiguration) }
        }
        var result = try Self(root: bundle(root, using: selected), configuration: selected,
            constantValues: constantValues, parameterNames: parameterNames,
            configurationNamespaceSources: configurationNamespaceSources,
            configurationDefinitionNames: configurationDefinitionNames,
            configurationModelValueSymbols: configurationModelValueSymbols,
            refinementModule: refinementModule,
            initialEvaluationFailure: initialEvaluationFailure,
            initialEvaluationFailureRecord: initialEvaluationFailureRecord, actionFailureOperators: actionFailureOperators,
            orderedActionFailures: orderedActionFailures, actions: actions,
            renderedPlusCalModule: selectedPlusCal,
            renderedPlusCalProfiles: renderedPlusCalProfiles,
            plusCalInitialSelection: plusCalInitialSelection,
            fairnessProfileOperators: fairnessProfileOperators,
            temporalObligations: temporalObligations.filter { names.contains($0.key) })
        result.publicActionChecks = try publicActions.enumerated().map { try result.publicActionCheck($0.element, index: $0.offset) }
        return result
    }

    /// Selects declared checks for an independent validation pass without rendering the model again.
    /// Symmetry defaults to disabled so the pass retains the complete, unreduced graph.
    public func tlaBundle(checking checks: Set<String>, checkDeadlock: Bool,
        symmetryReduction: SymmetryReduction = .disabled, behavior: ModelBehavior? = nil,
        postcondition: String? = nil) throws -> TLAModuleBundle {
        let selected = try configuration.selecting(checks, checkDeadlock: checkDeadlock, behavior: behavior)
            .selectingPostcondition(postcondition)
        let usesSymmetryReduction = try selected.usesSupportedSymmetryReduction(symmetryReduction)
        return TLAModuleBundle(
            root: .init(name: tlaBundle.root.name, tla: tlaBundle.root.tla,
                cfg: try selected.render(usesSymmetryReduction: usesSymmetryReduction)),
            imports: tlaBundle.imports, provenance: tlaBundle.provenance
        )
    }

    /// Select only checks declared by this rendered model, retaining their
    /// resolved formal names and TLC check kinds.
    public func checkSelection(checking names: Set<String>, checkDeadlock: Bool) throws -> RenderedCheckSelection {
        RenderedCheckSelection(configuration: try configuration.selecting(names, checkDeadlock: checkDeadlock))
    }

    /// Returns the source-faithful PlusCal bundle produced by rendering.
    public func plusCalBundle() throws -> TLAModuleBundle {
        guard let renderedPlusCalModule else {
            throw CompilationDiagnostic(
                code: .invalidAuthoredPlusCalPlan,
                stage: .rendering,
                path: "TLASpec.sourceAlgorithms",
                expected: "exactly one authored Algorithm",
                actual: "no authored PlusCal module in this compilation",
                nextSafeAction: "Compile one source model with one canonical Algorithm per exported module."
            )
        }
        return try renderedPlusCalModule.get().bundle
    }

    /// Selects checks on the already selected PlusCal behavior for an unreduced comparison.
    package func plusCalBundle(checking checks: Set<String>, checkDeadlock: Bool) throws -> TLAModuleBundle {
        let selected = try Self.selectingPlusCalChecks(checks, checkDeadlock: checkDeadlock,
            configuration: configuration, profileOperators: fairnessProfileOperators, initialSelection: plusCalInitialSelection)
        return try plusCalBundle().replacingConfiguration(selected.render(usesSymmetryReduction: false))
    }

    private static func selectingPlusCalChecks(
        _ checks: Set<String>, checkDeadlock: Bool,
        configuration: TLCConfiguration, profileOperators: [String: String],
        initialSelection: PlusCalInitialSelectionNames?) throws -> TLCConfiguration {
        let profileName = profileOperators.values.contains(configuration.specificationName) ? "Spec" : nil
        return try configuration.selecting(checks, checkDeadlock: checkDeadlock,
            specificationName: initialSelection?.specification ?? profileName, initialName: initialSelection?.initial)
    }
}

/// A rendered module bundle whose root keeps its frame, so definitions known only after rendering are written by
/// the frame rather than spliced into the text.
private struct FramedModuleBundle: Sendable {
    let source: TLAModuleSource
    private(set) var bundle: TLAModuleBundle

    init(source: TLAModuleSource, cfg: String?, imports: [TLAModuleFile], provenance: TLAModuleBundle.Provenance) {
        self.source = source
        bundle = TLAModuleBundle(root: .init(name: source.name, tla: source.text, cfg: cfg),
            imports: imports, provenance: provenance)
    }

    func appending(_ definitions: [String], cfg: String) -> Self {
        .init(source: source.appending(definitions), cfg: cfg, imports: bundle.imports, provenance: bundle.provenance)
    }

    func configured(_ cfg: String) -> Self {
        var result = self
        result.bundle = TLAModuleBundle(root: .init(name: bundle.root.name, tla: bundle.root.tla, cfg: cfg),
            imports: bundle.imports, provenance: bundle.provenance)
        return result
    }

    /// The module with its configured Int64 operations read as mathematical integers.
    func checkingView() throws -> Self {
        let view = try source.checkingView()
        guard view != source else { return self }
        return .init(source: view, cfg: bundle.root.cfg, imports: bundle.imports, provenance: bundle.provenance)
    }
}

/// A blocking, inspection-ready compiler failure.
public struct CompilationDiagnostic: Error, Sendable, Hashable, CustomStringConvertible {
    public enum Stage: String, Sendable, Hashable {
        case validation
        case lowering
        case binding
        case runtime
        case checking
        case rendering
        case linking
    }

    public enum Code: String, Sendable, Hashable {
        case invalidTypedRecordField
        case invalidTypedFunctionLiteral
        case invalidSequenceLength
        case invalidFiniteDomain
        case invalidFiniteDomainValue
        case invalidActionBinding
        case invalidAlgorithm
        case invalidAlgorithmFairnessPlacement
        case invalidAlgorithmAssumptionPlacement
        case invalidFormalDeclaration
        case invalidFormalOperatorApplication
        case missingVariableInitializer
        case invalidClosedValue
        case actionEnablednessInInitializer
        case cyclicActionEnabledness
        case cyclicVariableInitialization
        case stateDependentAssumption
        case emptySpecificationName
        case invalidSpecificationName
        case duplicateVariable
        case duplicateAction
        case duplicateInvariant
        case duplicateAlgorithm
        case invalidAuthoredPlusCalPlan
        case invalidSymmetryDeclaration
        case unsupportedSymmetryReduction
        case unsupportedFairnessProfile
        case duplicateRecordField
        case compilationIdentityMismatch
        case unsupportedGeneratedValueShape
        case unsupportedTypeParameterOperation
        case orderDependentTypeParameterUse
        case unsupportedCanonicalCandidateOrder
        /// A model spells one collection type two ways (a Swift `Set`/`Dictionary` and a `FormalSet`/`FormalDictionary`).
        case mixedCollectionSpelling
        /// A type that writes its own `==` or `hash(into:)` is used in model state.
        case customEqualityInModelState
        case unresolvedGeneratedValueShape
        case emptyFormalModuleClosure
        case cyclicFormalModule
        case conflictingFormalModuleSource
        case duplicateFormalModuleImport
        case invalidFormalModuleInstanceNamespace
        case duplicateFormalModuleInstanceNamespace
        case missingFormalModuleConfigurationTarget
        case duplicateFormalModuleConfiguration
        case duplicateFormalModuleReplacement
        case stateDependentFormalModuleReplacement
        case invalidFormalModuleArgument
        case duplicateFormalModuleArgument
        case duplicateFormalModuleSymbol
        case invalidRefinementName
        case duplicateRefinement
        case unresolvedRefinementInstance
        case unresolvedRefinementTarget
        case duplicateRefinementMapping
        case incompleteRefinementMapping
        case unknownRefinementMappingTarget
        case invalidRefinementParameterMapping
        case unsupportedRefinementTarget
        case stateDependentRefinementParameter
        case invalidFormalModuleParameter
        case duplicateFormalModuleParameter
        case unresolvedFormalModuleReplacement
        case unresolvedDirectModuleDependency
        case cyclicDirectModuleDependency
        case duplicateRenderedModuleDefinition
        case invalidControlLocationEncoding
        case unknownControlLocation
        case unknownReference
        case outOfScopeReference
        case assignmentToBinder
        case duplicateBinder
        case unresolvedImportedSymbol
        case rootWithoutBehavior
    }

    public let code: Code
    public let stage: Stage
    public let path: String
    public let expected: String
    public let actual: String
    public let nextSafeAction: String
    package var sourceOffset: Int?

    public init(
        code: Code,
        stage: Stage,
        path: String,
        expected: String,
        actual: String,
        nextSafeAction: String
    ) {
        self.code = code
        self.stage = stage
        self.path = path
        self.expected = expected
        self.actual = actual
        self.nextSafeAction = nextSafeAction
        sourceOffset = nil
    }

    public var description: String {
        "Compilation failed [\(code.rawValue)] at \(stage.rawValue) \(path). "
            + "Expected: \(expected). Actual: \(actual). "
            + "Next safe action: \(nextSafeAction)"
    }
}

private extension TLASpec {
    func validateSourceDeclarationNames() throws {
        if let diagnostic = diagnostics.first { throw diagnostic }
        guard name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            throw CompilationDiagnostic(
                code: .emptySpecificationName,
                stage: .validation,
                path: "specification.name",
                expected: "a non-empty specification name",
                actual: name,
                nextSafeAction: "Give the specification a stable name, then compile again."
            )
        }
        guard isTLADeclarationName(name) else {
            throw CompilationDiagnostic(
                code: .invalidSpecificationName,
                stage: .validation,
                path: "specification.name",
                expected: "a formal module identifier that is not a reserved word",
                actual: name,
                nextSafeAction: "Use an ASCII identifier that is not reserved by TLA+ or PlusCal."
            )
        }

        func requireDeclaration(_ value: String, kind: String, path: String) throws {
            guard isTLADeclarationName(value) else {
                throw CompilationDiagnostic(
                    code: .invalidFormalDeclaration,
                    stage: .validation,
                    path: path,
                    expected: "a formal identifier that is not a reserved word",
                    actual: "invalid \(kind) name '\(value)'",
                    nextSafeAction: "Use an ASCII identifier that is not reserved by TLA+."
                )
            }
        }

        let declarationGroups: [([String], String, String)] = [
            // A variable the compiler adds is checked under the formal name it is exported with.
            (variables.map { $0.origin == .compiler ? $0.tlaName ?? $0.name : $0.name }, "variable", "variables"),
            (constants.map(\.name), "constant", "constants"),
            (invariants.map(\.name), "invariant", "invariants"),
            (reachabilityProperties.map(\.name), "reachability property", "reachabilityProperties"),
            (temporalProperties.map(\.name), "temporal property", "temporalProperties"),
            (recursiveFuncs.map(\.name), "recursive operator", "recursiveFunctions"),
            (formalOperatorDefinitions.map(\.name), "formal operator", "formalOperators"),
            (moduleInstances.map(\.name), "module instance", "moduleInstances"),
            (refinements.map(\.name), "refinement", "refinements"),
            (generatedModelInstances.map(\.name), "generated model instance", "generatedModelInstances"),
            (generatedRefinements.map(\.name), "generated refinement", "generatedRefinements")
        ]

        for (names, kind, path) in declarationGroups {
            for (index, declaration) in names.enumerated() {
                try requireDeclaration(declaration, kind: kind, path: "\(path)[\(index)].name")
            }
        }

        for (configurationIndex, configuration) in importConfigurations.enumerated() {
            try requireDeclaration(
                configuration.moduleName,
                kind: "module",
                path: "importConfigurations[\(configurationIndex)].moduleName"
            )
            for (replacementIndex, replacement) in configuration.replacements.enumerated() {
                for (value, field) in [(replacement.operatorName, "operatorName"), (replacement.definitionName, "definitionName")] {
                    try requireDeclaration(
                        value,
                        kind: "module replacement",
                        path: "importConfigurations[\(configurationIndex)].replacements[\(replacementIndex)].\(field)"
                    )
                }
            }
        }
    }
}

extension TLASpec {
    /// Validates and identifies this specification before it reaches a formal
    /// consumer. Structural module linking is added to this gate by the linker.
    /// A specification built at run time is not an export input: a model reaches TLA+ through its Swift
    /// source (`CompiledModel`), so this gate is for the package's own compiler and tests.
    package func compile() throws -> CompiledSpecification {
        try validateSourceDeclarationNames()
        return try loweredSourceModel().compileLowered()
    }

    private func compileLowered() throws -> CompiledSpecification {
        let closure = try FormalModuleClosure.resolve(root: self)
        for entry in closure.entries where entry.id != closure.root.id {
            try entry.module.validateSourceDeclarationNames()
        }
        var compiledModules: [CompiledModule] = []
        var modelValues: Set<String> = []
        var exportedOperators: [String: [String: String]] = [:]
        let moduleDeclarations = Set(closure.entries.flatMap { $0.module.renderedDeclarationNames() })
        for entry in closure.entries {
            let source = try entry.id == closure.root.id ? self : entry.module.loweredSourceModel()
            let context = try closure.planContext(for: entry)
            let visible = source.importedOperatorNames(in: closure, exports: exportedOperators, instances: [])
            let compiled = try source.compileModule(in: context.closure,
                incomingModuleParameters: context.incomingModuleParameters, importedOperatorNames: visible,
                moduleDeclarations: moduleDeclarations, knownModelValues: modelValues)
            exportedOperators[entry.module.name] = compiled.bindings.sourceOperators.mapValues {
                compiled.bindings.operatorName($0)!
            }
            compiledModules.append(compiled)
            modelValues.formUnion(compiled.metadata.modelValueNames)
        }
        let instanceNamespaces = Set(compiledModules.flatMap { $0.layout.moduleInstances.map(\.namespace) })
        var unavailable = moduleDeclarations.subtracting(instanceNamespaces).union(modelValues)
        for compiled in compiledModules {
            unavailable.formUnion(compiled.metadata.constants.map(\.name))
            unavailable.formUnion(compiled.metadata.formalParameters.map(\.name))
            unavailable.formUnion(compiled.bindings.operatorNames.values)
            unavailable.formUnion(compiled.bindings.binders.values)
            unavailable.formUnion(compiled.layout.variables.map(\.formalName))
            unavailable.formUnion(compiled.layout.actions.map(\.renderedName))
            unavailable.formUnion(compiled.layout.properties.map(\.formalName))
            unavailable.formUnion((compiled.metadata.extendsModules + [.finiteSets, .sequences]
                + (compiled.metadata.symmetrySets.isEmpty ? [] : [.tlc])).flatMap(\.exportedDeclarationNames))
            unavailable.formUnion(compiled.requiredStandardModules.flatMap(\.exportedDeclarationNames))
            unavailable.formUnion(compiled.metadata.symmetrySets.map { "Symm\($0.variableName)" })
            unavailable.formUnion(compiled.semantics.formalModuleReplacements.map(\.definitionName))
            unavailable.formUnion(compiled.semantics.behavior.fairnessProfiles.map(\.operatorName))
            unavailable.formUnion(compiled.generatedRefinements.map(\.instanceName))
            for view in compiled.semantics.behavior.validationViews { unavailable.insert("__SwiftTLAView\(view.index)") }
            for scenario in compiled.semantics.behavior.validationScenarios {
                if let postcondition = scenario.postconditionName { unavailable.insert(postcondition) }
            }
        }
        var instanceReservations = unavailable.union(tlaPredefinedIdentifierNames)
            .union(["Init", "Next", "Spec", "vars", "StateConstraint", "ActionConstraint", "Terminating"])
        unavailable.formUnion(instanceReservations)
        unavailable.formUnion(instanceNamespaces)
        // Allocate after every module's bindings and values are known to avoid alias capture.
        for index in compiledModules.indices {
            compiledModules[index].layout.resolveModuleInstanceNames(reserving: instanceReservations, avoiding: &unavailable)
            instanceReservations.formUnion(compiledModules[index].layout.moduleInstances.map(\.formalName))
        }
        exportedOperators.removeAll(keepingCapacity: true)
        for index in compiledModules.indices {
            let compiled = compiledModules[index]
            var names = compiled.bindings.operatorNames
            for (source, rendered) in closure.entries[index].module.importedOperatorNames(in: closure,
                exports: exportedOperators, instances: compiled.layout.moduleInstances) {
                if let operation = compiled.bindings.sourceOperators[source] { names[operation] = rendered }
            }
            let owned = Array(compiled.semantics.operators.formalDefinitionIDs.prefix(compiled.metadata.formalDefinitionCount))
                + Array(compiled.semantics.operators.recursiveFunctionIDs.prefix(compiled.metadata.recursiveFunctionCount))
            for operation in owned where modelValues.contains(names[operation]!) {
                let name = StateExpr.freshBoundName(names[operation]!, avoiding: unavailable)
                names[operation] = name
                unavailable.insert(name)
            }
            compiledModules[index].bindings = .init(operatorNames: names, binders: compiled.bindings.binders,
                sourceOperators: compiled.bindings.sourceOperators)
            exportedOperators[compiled.metadata.name] = compiled.bindings.sourceOperators.mapValues { names[$0]! }
        }
        let module = compiledModules.removeLast()
        let imports = compiledModules
        let layout = module.layout
        let semantics = module.semantics
        let identity = folding(module.foldedInitializations).compilationIdentity
        let provenance = TLAModuleBundle.Provenance.compiled(
            identity: identity,
            ownership: closure.entries.map {
                .init(moduleName: $0.module.name, owningRoot: $0.owningRoot, structuralPath: $0.structuralPath)
            },
            dependencies: closure.edges.map {
                .init(importingModule: $0.fromModule, importedModule: $0.toModule, structuralPath: $0.structuralPath)
            }
        )
        let description = CompilationDescription(
            name: name,
            identity: identity,
            parameters: layout.parameters.map {
                .init(name: $0.reference.name, displayName: $0.reference.displayLabel ?? $0.reference.name)
            },
            variables: layout.variables.map {
                .init(name: $0.declaration.name, displayName: $0.displayLabel ?? $0.declaration.name,
                    sourceOffset: $0.declaration.sourceOffset)
            },
            actions: layout.actions.map {
                .init(
                    name: $0.declaration.name,
                    renderedName: $0.renderedName,
                    sourceOffset: $0.declaration.sourceOffset
                )
            },
            algorithms: sourceAlgorithms.map {
                .init(name: $0.model.name, displayName: $0.model.displayLabel ?? $0.model.name)
            },
            invariants: layout.stateProperties.filter { $0.declaration.kind == .invariant }.map(\.declaration.name),
            reachabilityProperties: layout.stateProperties.filter { $0.declaration.kind == .reachability }.map(\.declaration.name),
            temporalProperties: layout.temporalProperties.map(\.declaration.name),
            refinements: (layout.refinementProperties + layout.generatedRefinementProperties).map(\.declaration.name),
            stateConstraint: semantics.behavior.constraint.map { _ in "StateConstraint" },
            actionConstraint: semantics.behavior.actionConstraint.map { _ in "ActionConstraint" },
            procedures: layout.procedures.map {
                .init(
                    algorithm: $0.algorithm,
                    name: $0.name,
                    sourceOffset: $0.sourceOffset
                )
            },
            controlLocations: layout.controlLocations.map {
                .init(
                    owner: $0.owner.description,
                    sourceName: $0.sourceName,
                    renderedName: $0.renderedName,
                    sourceOffset: nil
                )
            },
            imports: closure.entries.filter { $0.id != closure.root.id }.map {
                .init(
                    name: $0.module.name,
                    owningRoot: $0.owningRoot,
                    structuralPath: $0.structuralPath
                )
            }
        )
        return CompiledSpecification(description: description, module: module, imports: imports, provenance: provenance)
    }

    private func importedOperatorNames(in closure: FormalModuleClosure,
        exports: [String: [String: String]], instances: [CompiledModuleInstanceLayout]) -> [String: String] {
        var visible: [String: String] = [:]
        for edge in closure.edges where edge.fromModule == name {
            for (source, rendered) in exports[edge.toModule, default: [:]] {
                if case .namedInstance(let namespace, _) = edge.kind {
                    let formalName = instances.first { $0.namespace == namespace }?.formalName ?? namespace
                    visible["\(namespace)!\(source)"] = "\(formalName)!\(rendered)"
                } else {
                    visible[source] = rendered
                }
            }
        }
        return visible
    }

    private func compileModule(
        in closure: FormalModuleClosure,
        incomingModuleParameters: [FormalModuleReplacement],
        importedOperatorNames: [String: String],
        moduleDeclarations: Set<String>,
        knownModelValues: Set<String>
    ) throws -> CompiledModule {
        try validateUnique(variables.map(\.name), code: .duplicateVariable, path: "variables")
        try validateUnique(actions.map(\.name), code: .duplicateAction, path: "actions")
        try validateUnique(invariants.map(\.name), code: .duplicateInvariant, path: "invariants")
        try validateUnique((invariants + reachabilityProperties).map(\.name) + temporalProperties.map(\.name),
            code: .duplicateInvariant, path: "properties")
        try validateSymmetryDeclarations()
        try validateRefinements()
        try validateGeneratedRefinements()
        let definitionOrder = try orderedDirectDefinitions()
        var layout = CompiledLayout(source: self)
        var formalControlNames: Set<String> = []
        if let duplicate = layout.controlLocations.map(\.formalName).first(where: {
            !formalControlNames.insert($0).inserted
        }) {
            throw CompilationDiagnostic(
                code: .invalidControlLocationEncoding,
                stage: .lowering,
                path: "algorithm.controlLocations",
                expected: "a distinct formal value for every control location",
                actual: "multiple control locations encode as '\(duplicate)'",
                nextSafeAction: "Report this compiler defect; no generated output is safe to use."
            )
        }
        var lowerer = CompiledLowerer(
            spec: self, closure: closure, layout: layout,
            incomingModuleParameters: incomingModuleParameters, importedOperatorNames: importedOperatorNames
        )
        var semantics = try lowerer.lower(spec: self)
        let preferredStart = try self.preferredStart?.map { start in
            (field: start.field, value: CompiledValue(formal:
                try lowerer.closedValue(start.value, at: "variables.\(start.field).preferredStart")))
        }
        let authoredAlgorithm: (plan: CompiledAuthoredPlusCalAlgorithmPlan, declarations: AuthoredPlusCalDeclarationOrder)?
        if sourceAlgorithms.count == 1, let plan = authoredPlusCalAlgorithmPlan {
            authoredAlgorithm = (try lowerer.authoredPlusCalPlan(plan), try AuthoredPlusCalDeclarationOrder(source: self))
        } else {
            authoredAlgorithm = nil
        }
        let refinements = try compiledRefinements(lowerer: &lowerer, layout: layout, semantics: semantics)
        let compiledGenerated = try compiledGeneratedRefinements(
            lowerer: &lowerer, layout: layout, semantics: semantics)
        semantics.operators = lowerer.operators
        semantics.operators.resolveDependencies()
        let parameterVariables = Dictionary(uniqueKeysWithValues:
            (authoredAlgorithm?.plan.procedures ?? []).flatMap { zip($0.parameters, $0.parameterVariables) })
        let standardModules = Set(extendsModules + [.finiteSets, .sequences]
            + (symmetrySets.isEmpty ? [] : [.tlc])).union(lowerer.requiredStandardModules)
        let importedNames = Set(standardModules.flatMap(\.exportedDeclarationNames))
        var operatorReservations = Set(constants.map(\.name))
        operatorReservations.formUnion(formalParameters.map(\.name))
        operatorReservations.formUnion(moduleInstances.map(\.name))
        operatorReservations.formUnion(generatedModelInstances.map(\.name))
        operatorReservations.formUnion(symmetrySets.map { "Symm\($0.variableName)" })
        operatorReservations.formUnion(incomingModuleParameters.map(\.operatorName))
        operatorReservations.formUnion(semantics.behavior.fairnessProfiles.map(\.operatorName))
        operatorReservations.formUnion(["Init", "Next", "Spec", "vars"])
        operatorReservations.formUnion(tlaPredefinedIdentifierNames)
        if authoredAlgorithm != nil { operatorReservations.insert("Terminating") }
        if semantics.behavior.constraint != nil { operatorReservations.insert("StateConstraint") }
        if semantics.behavior.actionConstraint != nil { operatorReservations.insert("ActionConstraint") }
        for view in semantics.behavior.validationViews { operatorReservations.insert("__SwiftTLAView\(view.index)") }
        for scenario in semantics.behavior.validationScenarios {
            if let postcondition = scenario.postconditionName { operatorReservations.insert(postcondition) }
        }
        operatorReservations.formUnion(knownModelValues)
        // A requested parameter name owns the TLA symbol. The model value keeps
        // its name in data and gets a separate declaration for use in expressions.
        let aliasedModelValues = lowerer.modelValueNames.intersection(layout.parameters.compactMap {
            $0.reference.tlaName
        }).subtracting(knownModelValues)
        let bindings = lowerer.bindings(reserving: importedNames.union(knownModelValues), operatorReservations: operatorReservations,
            avoiding: moduleDeclarations, aliasingModelValues: aliasedModelValues)
        var occupied = renderedDeclarationNames(includingActions: false, includingVariables: false, includingProperties: false)
            .union(importedNames)
            .union(tlaPredefinedIdentifierNames)
            .union(lowerer.modelValueNames).union(knownModelValues)
            .union(bindings.binders.filter { parameterVariables[$0.key] == nil }.values)
            .union(bindings.operatorNames.values)
            .union(symmetrySets.map { "Symm\($0.variableName)" })
            .union(incomingModuleParameters.map(\.operatorName))
            .union(generatedModelInstances.map(\.name))
            .union(semantics.behavior.fairnessProfiles.map(\.operatorName))
        for view in semantics.behavior.validationViews { occupied.insert("__SwiftTLAView\(view.index)") }
        for scenario in semantics.behavior.validationScenarios {
            if let postcondition = scenario.postconditionName { occupied.insert(postcondition) }
        }
        if semantics.behavior.constraint != nil { occupied.insert("StateConstraint") }
        if semantics.behavior.actionConstraint != nil { occupied.insert("ActionConstraint") }
        var propertyReservations = occupied
        if authoredAlgorithm != nil { propertyReservations.insert("Terminating") }
        layout.resolvePropertyNames(reserving: propertyReservations, directBehavior: sourceAlgorithms.isEmpty)
        occupied.insert(layout.specificationName)
        let propertyNames = Dictionary(uniqueKeysWithValues: layout.properties.map { ($0.id, $0.formalName) })
        semantics.behavior.resolvePropertyNames(propertyNames)
        let resolvedRefinements = refinements.map {
            CompiledRefinement(id: $0.id, name: propertyNames[$0.id]!, instance: $0.instance,
                operator: $0.operator, abstract: $0.abstract, variableMappings: $0.variableMappings)
        }
        let resolvedGenerated = compiledGenerated.map {
            CompiledGeneratedModelRefinement(id: $0.id, name: propertyNames[$0.id]!, instanceName: $0.instanceName,
                targetModelType: $0.targetModelType, behavior: $0.behavior, parameters: $0.parameters, state: $0.state)
        }
        occupied.formUnion(propertyNames.values)
        var variableReservations = occupied
        if authoredAlgorithm != nil { variableReservations.insert("Terminating") }
        let nameRequests = parameters.map { ($0.reference.name, $0.reference.tlaName) }
            + variables.map { ($0.name, $0.tlaName) }
        if nameRequests.contains(where: { $0.1 != nil }) {
            let declarationsByName = Dictionary(grouping: nameRequests, by: { $0.1 ?? $0.0 })
            let otherDeclarations = renderedDeclarationNames(includingVariables: false)
            for (swiftName, request) in nameRequests {
                guard let request else { continue }
                guard isTLADeclarationName(request), tlaDeclarationStem(request) == request,
                      !operatorReservations.contains(request),
                      declarationsByName[request]?.count == 1, !otherDeclarations.contains(request) else {
                    let owners = declarationsByName[request]?.map { $0.0 }.joined(separator: ", ") ?? swiftName
                    throw exactNameDiagnostic(owners, request)
                }
            }
        }
        layout.resolveVariableNames(reserving: variableReservations)
        for (source, allocated) in zip(variables, layout.variables) {
            if let request = source.tlaName, request != allocated.formalName {
                throw exactNameDiagnostic(source.name, request)
            }
        }
        for parameter in layout.parameters {
            if let request = parameter.reference.tlaName, bindings.binders[parameter.binder] != request {
                throw exactNameDiagnostic(parameter.reference.name, request)
            }
        }
        let parameterNames = parameterVariables.mapValues { layout.variables[$0.ordinal].formalName }
        let resolvedBindings = CompiledBindingTable(operatorNames: bindings.operatorNames,
            binders: bindings.binders.merging(parameterNames) { _, name in name },
            sourceOperators: bindings.sourceOperators)
        occupied.formUnion(layout.variables.map(\.formalName))
        let directNext = layout.actions.count == 1 && layout.actions[0].renderedName == "Next"
            && semantics.behavior.actions.count == 1
            && semantics.behavior.actions[0].bindings.isEmpty && !occupied.contains("Next")
        // Model values and generated operator/binder names are complete only after lowering.
        var actionReservations = occupied
        if authoredAlgorithm != nil, !layout.actions.contains(where: \.isTermination) {
            actionReservations.insert("Terminating")
        }
        layout.resolveActionNames(reserving: actionReservations, preservingDirectNext: directNext)
        try validateAuthoredProperties(algorithm: authoredAlgorithm?.plan, layout: layout)
        let constantReservations = occupied.subtracting(constants.map(\.name))
            .union(importedNames).union(tlaPredefinedIdentifierNames)
            .union(lowerer.modelValueNames).union(knownModelValues)
            .union(formalParameters.map(\.name)).union(resolvedBindings.binders.values)
            .union(resolvedBindings.operatorNames.values).union(layout.actions.map(\.renderedName))
            .union(layout.properties.map(\.formalName)).union(layout.variables.map(\.formalName))
            .union(["Init", "Next", "Spec", "vars"])
            .union(authoredAlgorithm == nil ? [] : ["Terminating"])
        return CompiledModule(
            metadata: .init(source: self, modelValueNames: lowerer.modelValueNames,
                reserving: constantReservations, aliasingModelValues: aliasedModelValues),
            layout: layout, bindings: resolvedBindings, semantics: semantics,
            refinements: resolvedRefinements, generatedRefinements: resolvedGenerated,
            authoredAlgorithm: authoredAlgorithm,
            requiredStandardModules: lowerer.requiredStandardModules,
            definitionsBeforeInstances: definitionOrder.beforeInstances,
            definitionsAfterInstances: definitionOrder.afterInstances,
            foldedInitializations: lowerer.foldedInitializations,
            preferredStart: preferredStart
        )
    }

    /// Resolve declaration order before a renderer consumes the compiled module.
    private func orderedDirectDefinitions() throws -> (beforeInstances: [Int], afterInstances: [Int]) {
        let definitions = formalOperatorDefinitions
        try validateUnique(definitions.map(\.name), code: .duplicateRenderedModuleDefinition, path: "definitions")
        let instanceNames = Set(moduleInstances.map(\.name))
        let declaredNames = instanceNames.union(definitions.map(\.name))
        for definition in definitions {
            for dependency in definition.plusCalDependencies where !declaredNames.contains(dependency) {
                throw CompilationDiagnostic(
                    code: .unresolvedDirectModuleDependency,
                    stage: .linking,
                    path: "definitions.\(definition.name).dependencies.\(dependency)",
                    expected: "a definition or INSTANCE declared by this module",
                    actual: "no declaration named '\(dependency)'",
                    nextSafeAction: "Declare the dependency or remove it from dependsOn, then compile again."
                )
            }
        }
        // Definitions are numbered from one in declaration order. A dependency on an instance is met once the
        // instances are declared, so it only moves the definition to the second group.
        let numbers = Dictionary(uniqueKeysWithValues: definitions.enumerated().map { ($1.name, $0 + 1) })
        let order = try ExportGraph.definitionOrder(
            dependencies: definitions.map { definition in
                definition.plusCalDependencies.filter { !instanceNames.contains($0) }.compactMap { numbers[$0] }
            },
            readsInstance: definitions.map { !instanceNames.isDisjoint(with: $0.plusCalDependencies) })
        guard order.unplaced.isEmpty else {
            throw CompilationDiagnostic(
                code: .cyclicDirectModuleDependency,
                stage: .linking,
                path: "definitions",
                expected: "an acyclic declaration dependency graph",
                actual: order.unplaced.map { definitions[$0 - 1].name }.joined(separator: ", "),
                nextSafeAction: "Break the declaration cycle, then compile again."
            )
        }
        return (order.beforeInstances.map { $0 - 1 }, order.afterInstances.map { $0 - 1 })
    }

    private func validateUnique(
        _ names: [String],
        code: CompilationDiagnostic.Code,
        path: String
    ) throws {
        var seen: Set<String> = []
        for name in names where !seen.insert(name).inserted {
            throw CompilationDiagnostic(
                code: code,
                stage: .validation,
                path: "\(path).\(name)",
                expected: "one declaration named '\(name)'",
                actual: "multiple declarations named '\(name)'",
                nextSafeAction: "Rename or remove the duplicate declaration, then compile again."
            )
        }
    }

    private func validateRefinements() throws {
        try validateUnique(refinements.map(\.name), code: .duplicateRefinement, path: "refinements")
        var linkedInstances: Set<String> = []
        let declarationNames = Set(formalOperatorDefinitions.map(\.name))
            .union(invariants.map(\.name))
            .union(reachabilityProperties.map(\.name))
            .union(temporalProperties.map(\.name))
            .union(recursiveFuncs.map(\.name))
        for refinement in refinements {
            guard linkedInstances.insert(refinement.instance.namespace).inserted else {
                throw CompilationDiagnostic(
                    code: .duplicateRefinement,
                    stage: .linking,
                    path: "refinements.\(refinement.name).instance",
                    expected: "one refinement declaration for each module instance",
                    actual: "a second refinement for \(refinement.instance.namespace)",
                    nextSafeAction: "Keep one refinement mapping for that instance."
                )
            }
            guard !refinement.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CompilationDiagnostic(
                    code: .invalidRefinementName,
                    stage: .validation,
                    path: "refinements",
                    expected: "a non-empty refinement name",
                    actual: "an empty name",
                    nextSafeAction: "Name the refinement, then compile again."
                )
            }
            guard !declarationNames.contains(refinement.name) else {
                throw CompilationDiagnostic(
                    code: .duplicateRefinement,
                    stage: .validation,
                    path: "refinements.\(refinement.name)",
                    expected: "a refinement name distinct from other module declarations",
                    actual: "a duplicate declaration named \(refinement.name)",
                    nextSafeAction: "Rename the refinement or the conflicting declaration, then compile again."
                )
            }
            guard let instance = moduleInstances.first(where: refinement.instance.resolves) else {
                throw CompilationDiagnostic(
                    code: .unresolvedRefinementInstance,
                    stage: .linking,
                    path: "refinements.\(refinement.name).instance",
                    expected: "a directly declared module instance",
                    actual: "no matching instance",
                    nextSafeAction: "Declare the referenced Instance in this specification, then compile again."
                )
            }
            let target: String
            switch refinement.operator {
            case .spec: target = "Spec"
            case .liveSpec, .liveSpecEquals:
                throw CompilationDiagnostic(
                    code: .unsupportedRefinementTarget,
                    stage: .validation,
                    path: "refinements.\(refinement.name).target",
                    expected: "a locally checked refinement target",
                    actual: "\(refinement.operator) requires temporal refinement checking",
                    nextSafeAction: "Use a .spec refinement."
                )
            }
            let targetModel = try instance.module.loweredSourceModel()
            let targetClosure = try FormalModuleClosure.resolve(root: targetModel)
            let exportsTarget: Bool
            switch refinement.operator {
            case .spec:
                exportsTarget = !targetModel.variables.isEmpty || !targetModel.actions.isEmpty
                    || targetClosure.linkedOperators.formalOperatorDefinitions.contains(where: { $0.name == target })
            case .liveSpec, .liveSpecEquals:
                exportsTarget = false
            }
            guard exportsTarget else {
                throw CompilationDiagnostic(
                    code: .unresolvedRefinementTarget,
                    stage: .linking,
                    path: "refinements.\(refinement.name).target",
                    expected: "the instance module to export \(target)",
                    actual: "\(instance.module.name) does not export \(target)",
                    nextSafeAction: "Declare a typed Spec target in \(instance.module.name), then compile again."
                )
            }
            let targets = targetModel.formalParameters.map(\.name) + targetModel.variables.map(\.name)
            let mapped = refinement.mappings.map(\.target)
            var seenMappings: Set<String> = []
            if let duplicate = mapped.first(where: { !seenMappings.insert($0).inserted }) {
                throw CompilationDiagnostic(
                    code: .duplicateRefinementMapping,
                    stage: .validation,
                    path: "refinements.\(refinement.name).mappings.\(duplicate)",
                    expected: "one mapping for each abstract declaration",
                    actual: "multiple mappings for \(duplicate)",
                    nextSafeAction: "Keep one mapping for that abstract declaration, then compile again."
                )
            }
            if let unknown = mapped.first(where: { !targets.contains($0) }) {
                throw CompilationDiagnostic(
                    code: .unknownRefinementMappingTarget,
                    stage: .binding,
                    path: "refinements.\(refinement.name).mappings.\(unknown)",
                    expected: "a variable or parameter declared by \(targetModel.name)",
                    actual: "an undeclared refinement target",
                    nextSafeAction: "Map a declaration exported by the abstract module, then compile again."
                )
            }
            if Set(mapped) != Set(targets) {
                let missing = targets.filter { !mapped.contains($0) }
                throw CompilationDiagnostic(
                    code: .incompleteRefinementMapping,
                    stage: .binding,
                    path: "refinements.\(refinement.name).mappings",
                    expected: "mappings for \(targets.joined(separator: ", "))",
                    actual: missing.isEmpty ? "a non-total mapping" : "missing \(missing.joined(separator: ", "))",
                    nextSafeAction: "Map every abstract variable and formal parameter, then compile again."
                )
            }
            guard instance.arguments.isEmpty else {
                throw CompilationDiagnostic(
                    code: .invalidRefinementParameterMapping,
                    stage: .linking,
                    path: "refinements.\(refinement.name).instance",
                    expected: "an Instance without substitutions",
                    actual: "INSTANCE substitutions duplicate the refinement mapping",
                    nextSafeAction: "Move every substitution into Refinement."
                )
            }
        }
    }

    private func validateGeneratedRefinements() throws {
        try validateUnique(generatedModelInstances.map(\.name), code: .duplicateRefinement,
            path: "generatedModelInstances")
        try validateUnique(generatedRefinements.map(\.name), code: .duplicateRefinement,
            path: "generatedRefinements")
        let occupied = Set(variables.map(\.name) + actions.map(\.name) + invariants.map(\.name)
            + reachabilityProperties.map(\.name) + temporalProperties.map(\.name)
            + formalOperatorDefinitions.map(\.name) + recursiveFuncs.map(\.name)
            + moduleInstances.map(\.name) + refinements.map(\.name))
        for instance in generatedModelInstances {
            guard !occupied.contains(instance.name), !instance.targetModelType.isEmpty else {
                throw CompilationDiagnostic(code: .duplicateRefinement, stage: .validation,
                    path: "generatedModelInstances.\(instance.name)",
                    expected: "a distinct bound generated-model type and instance",
                    actual: instance.targetModelType,
                    nextSafeAction: "Use a distinct let-bound generated model instance.")
            }
            try validateUnique(instance.fieldBindings.map(\.fieldName),
                code: .duplicateRefinementMapping, path: "generatedModelInstances.\(instance.name).bindings")
        }
        let instanceNames = Set(generatedModelInstances.map(\.name))
        for refinement in generatedRefinements {
            guard !occupied.contains(refinement.name), !instanceNames.contains(refinement.name) else {
                throw CompilationDiagnostic(code: .duplicateRefinement, stage: .validation,
                    path: "generatedRefinements.\(refinement.name)",
                    expected: "a property identity distinct from other declarations",
                    actual: refinement.name,
                    nextSafeAction: "Use a distinct let binding for the refinement.")
            }
            guard instanceNames.contains(refinement.instanceName) else {
                throw CompilationDiagnostic(code: .unresolvedRefinementInstance, stage: .linking,
                    path: "generatedRefinements.\(refinement.name).instance",
                    expected: "a registered generated-model Instance",
                    actual: refinement.instanceName,
                    nextSafeAction: "Register the bound Instance before its Refinement.")
            }
            try validateUnique(refinement.fieldMappings.map(\.fieldName),
                code: .duplicateRefinementMapping, path: "generatedRefinements.\(refinement.name).mappings")
        }
    }

    private func compiledGeneratedRefinements(
        lowerer: inout CompiledLowerer,
        layout: CompiledLayout,
        semantics: CompiledSemantics
    ) throws -> [CompiledGeneratedModelRefinement] {
        try zip(generatedRefinements, layout.generatedRefinementProperties).map { refinement, property in
            guard let instance = generatedModelInstances.first(where: { $0.name == refinement.instanceName }) else {
                throw CompilationDiagnostic(code: .unresolvedRefinementInstance, stage: .linking,
                    path: "generatedRefinements.\(refinement.name).instance",
                    expected: "a registered generated-model Instance", actual: refinement.instanceName,
                    nextSafeAction: "Register the bound Instance before its Refinement.")
            }
            let parameters = try instance.fieldBindings.map { binding in
                let expression = try lowerer.refinementExpression(binding.source,
                    at: "generatedModelInstances.\(instance.name).bindings.\(binding.fieldName)")
                let requirements = expression.stateRequirements(operators: lowerer.operators)
                guard requirements.variables.isEmpty && !requirements.requiresCompleteState else {
                    throw CompilationDiagnostic(code: .stateDependentRefinementParameter, stage: .binding,
                        path: "generatedModelInstances.\(instance.name).bindings.\(binding.fieldName)",
                        expected: "a state-independent abstract configuration value",
                        actual: "an expression that reads concrete model state",
                        nextSafeAction: "Bind the abstract parameter from concrete configuration only.")
                }
                return CompiledGeneratedModelBinding(fieldName: binding.fieldName,
                    value: .init(expression: expression, operators: lowerer.operators,
                        actionDependencies: semantics.behavior.enabledActionDependencies), projected: binding.projected,
                    expectedType: binding.valueType)
            }
            let state = try refinement.fieldMappings.map { mapping in
                let expression = try lowerer.refinementExpression(mapping.source,
                    at: "generatedRefinements.\(refinement.name).mappings.\(mapping.fieldName)")
                return CompiledGeneratedModelBinding(fieldName: mapping.fieldName,
                    value: .init(expression: expression, operators: lowerer.operators,
                        actionDependencies: semantics.behavior.enabledActionDependencies),
                    projected: mapping.projected, expectedType: mapping.valueType)
            }
            return .init(id: property.id, name: refinement.name,
                instanceName: instance.name, targetModelType: instance.targetModelType,
                behavior: refinement.behavior,
                parameters: parameters, state: state)
        }
    }

    private func compiledRefinements(
        lowerer: inout CompiledLowerer,
        layout: CompiledLayout,
        semantics: CompiledSemantics
    ) throws -> [CompiledRefinement] {
        return try zip(refinements, layout.refinementProperties).map { refinement, property in
            guard let instanceOffset = moduleInstances.firstIndex(where: refinement.instance.resolves) else {
                throw CompilationDiagnostic(
                    code: .unresolvedRefinementInstance,
                    stage: .linking,
                    path: "refinements.\(refinement.name).instance",
                    expected: "a directly declared module instance",
                    actual: "no matching instance",
                    nextSafeAction: "Declare the referenced Instance in this specification, then compile again."
                )
            }
            let instance = moduleInstances[instanceOffset]
            guard let instanceID = layout.moduleInstanceID(named: instance.name) else {
                throw CompilationDiagnostic(
                    code: .unresolvedRefinementInstance,
                    stage: .linking,
                    path: "refinements.\(refinement.name).instance",
                    expected: "the compiled instance identity",
                    actual: "no compiled instance identity",
                    nextSafeAction: "Compile the source model again."
                )
            }
            let abstractModule = try instance.module.loweredSourceModel()
            let mappings = Dictionary(uniqueKeysWithValues: refinement.mappings.map { ($0.target, $0.source) })
            let modelParametersByBinder = Dictionary(uniqueKeysWithValues: layout.parameters.map {
                ($0.binder, $0.reference)
            })
            var modelParameterDependencies: Set<ParameterReference> = []
            let parameters = Dictionary(uniqueKeysWithValues: try abstractModule.formalParameters.map { parameter in
                guard let source = mappings[parameter.name] else {
                    throw CompilationDiagnostic(
                        code: .incompleteRefinementMapping,
                        stage: .binding,
                        path: "refinements.\(refinement.name).mappings.\(parameter.name)",
                        expected: "an explicit mapping",
                        actual: "no mapping",
                        nextSafeAction: "Map every abstract declaration, then compile again."
                    )
                }
                let compiled = try lowerer.refinementExpression(
                    source,
                    at: "refinements.\(refinement.name).mappings.\(parameter.name)"
                )
                var pending = [compiled]
                while let expression = pending.popLast() {
                    if case .boundValue(let binder) = expression.operation,
                       let reference = modelParametersByBinder[binder] {
                        modelParameterDependencies.insert(reference)
                    }
                    pending.append(contentsOf: expression.children)
                }
                let dependencies = compiled.stateRequirements(operators: lowerer.operators)
                guard dependencies.variables.isEmpty && dependencies.requiresCompleteState == false else {
                    throw CompilationDiagnostic(
                        code: .stateDependentRefinementParameter,
                        stage: .binding,
                        path: "refinements.\(refinement.name).mappings.\(parameter.name)",
                        expected: "a state-independent module parameter",
                        actual: "a mapping that reads concrete state",
                        nextSafeAction: "Use a constant mapping for the abstract module parameter."
                    )
                }
                return (parameter.name, source)
            })
            var specialized = abstractModule.specializing(parameters: parameters)
            let parameterDependencies = parameters.values.reduce(into: Set<String>()) {
                $0.formUnion($1.freeVariableNames)
            }
            specialized.formalParameters += formalParameters.filter {
                parameterDependencies.contains($0.name)
                    && !specialized.formalParameters.contains($0)
            }
            specialized.parameters += self.parameters.filter { modelParameterDependencies.contains($0.reference) }
            // A TLC exploration constraint is configuration, not part of C!Spec.
            specialized.constraints = []
            specialized.actionConstraints = []
            return .init(
                id: property.id,
                name: refinement.name,
                instance: instanceID,
                operator: refinement.operator,
                abstract: try specialized.compile(),
                variableMappings: try abstractModule.variables.map { variable in
                    guard let source = mappings[variable.name] else {
                        throw CompilationDiagnostic(
                            code: .incompleteRefinementMapping,
                            stage: .binding,
                            path: "refinements.\(refinement.name).mappings.\(variable.name)",
                            expected: "an explicit mapping",
                            actual: "no mapping",
                            nextSafeAction: "Map every abstract declaration, then compile again."
                        )
                    }
                    let expression = try lowerer.refinementExpression(
                        source,
                        at: "refinements.\(refinement.name).mappings.\(variable.name)"
                    )
                    return .init(expression: expression, operators: lowerer.operators,
                        actionDependencies: semantics.behavior.enabledActionDependencies)
                }
            )
        }
    }

    /// This specification with each closed initial value replaced by the literal it folded to. The identity names
    /// the folded specification, the same one a literal initial value gives.
    private func folding(_ values: [String: TLAValue]) -> TLASpec {
        guard !values.isEmpty else { return self }
        var folded = self
        folded.variables = variables.map { variable in
            guard case .closed = variable.initialization, let value = values[variable.name] else { return variable }
            return NamedVar(name: variable.name, initialization: .value(value), tlaName: variable.tlaName,
                displayLabel: variable.displayLabel, generatedSwiftType: variable.generatedSwiftType,
                resolvedValueType: variable.resolvedValueType,
                authoredSwiftType: variable.authoredSwiftType, origin: variable.origin)
        }
        return folded
    }

    var compilationIdentity: CompilationIdentity {
        var encoder = CanonicalSpecificationEncoder()
        let source = encoder.encode(self)
        let value = SHA256.hash(data: Data(source.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return .init(value: value)
    }
}

private func directActionCalls(
    _ actions: [CompiledAction],
    emittedActionNames: [ActionID: String]
) throws -> [(call: CompiledActionCall, renderedName: String)] {
    var calls: [(call: CompiledActionCall, renderedName: String)] = []
    for action in actions where action.bindings.allSatisfy({ $0.literalMembers != nil }) {
        guard let emittedName = emittedActionNames[action.id] else {
            throw CompilationDiagnostic(
                code: .compilationIdentityMismatch,
                stage: .rendering,
                path: "actions[\(action.id.ordinal)]",
                expected: "a rendered action name",
                actual: "no rendered name",
                nextSafeAction: "Compile the source model again."
            )
        }
        let domains = action.bindings.compactMap(\.literalMembers)
        func addCalls(_ position: Int, arguments: [CompiledValue], indices: [Int]) {
            guard position < action.bindings.count else {
                let suffix = indices.isEmpty ? "" : "__\(indices.map(String.init).joined(separator: "_"))"
                calls.append((
                    call: .init(action: action.id, arguments: arguments),
                    renderedName: "\(emittedName)\(suffix)"
                ))
                return
            }
            for (index, value) in domains[position].enumerated() {
                addCalls(position + 1, arguments: arguments + [value], indices: indices + [index])
            }
        }
        addCalls(0, arguments: [], indices: [])
    }
    return calls
}

/// Encodes the lowered declaration plan with unambiguous field boundaries.
private struct CanonicalSpecificationEncoder {
    private var output = ""
    private var preservesActionEvaluation = false

    mutating func encode(_ spec: TLASpec) -> String {
        specification(spec)
        return output
    }

    private mutating func field(_ name: String, _ value: String) {
        output += "\(name.utf8.count):\(name)\(value.utf8.count):\(value)"
    }

    private mutating func list<T>(_ name: String, _ values: [T], _ encode: (T) -> String) {
        field("\(name).count", String(values.count))
        for (index, value) in values.enumerated() {
            field("\(name)[\(index)]", encode(value))
        }
    }

    private mutating func specification(_ spec: TLASpec) {
        preservesActionEvaluation = !spec.checkingRegisters.isEmpty
        field("spec.name", spec.name)
        let layout = CompiledLayout(source: spec)
        field("declarationLayout", layout.canonicalEncoding)
        list("variables", spec.variables, canonicalVariable)
        let constants = spec.constants.sorted { $0.name < $1.name }.map {
            node("constant", [$0.name, canonicalValue($0.value)])
        }
        list("constants", constants) { $0 }
        if !spec.checkingRegisters.isEmpty {
            let registers = spec.checkingRegisters.map {
                node("checkingRegister", [$0.reference.name, $0.swiftType, canonicalExpression($0.initial)])
            }
            list("checkingRegisters", registers) { $0 }
        }
        if !spec.parameters.isEmpty {
            let parameters = spec.parameters.map {
                node("parameter", [$0.reference.name, $0.swiftType, canonicalExpression($0.domain)] + ($0.reference.tlaName.map { [$0] } ?? []))
            }
            list("parameters", parameters) { $0 }
        }
        let formalParameters = spec.formalParameters.map {
            node("formal-parameter", [$0.name, $0.kind.rawValue])
        }
        if !spec.stateViews.isEmpty {
            let views = spec.stateViews.map { node("view", [$0.name, canonicalExpression($0.expression)]) }
            list("views", views) { $0 }
        }
        if !spec.validationScenarios.isEmpty {
            let properties = layout.properties
            let scenarios = spec.validationScenarios.map { scenario in
                node("scenario", [scenario.name,
                    canonicalList(scenario.bindings.map { node("binding", [$0.parameter.name, canonicalExpression($0.value)]) }),
                    canonicalList(scenario.expectations.map { expectation in
                        let property = properties.first { $0.reference == expectation.property }
                        return node("expect", [canonicalOptional(property.map { String($0.id.ordinal) }), expectation.expected.rawValue])
                    }),
                    canonicalList(scenario.deadlockExpectations.map(\.rawValue)),
                    canonicalList(scenario.propertySelections.map { selected in
                        canonicalList(selected.map { reference in
                            canonicalOptional(properties.first { $0.reference == reference }.map { String($0.id.ordinal) })
                        })
                    }),
                    canonicalList(scenario.deadlockSelections.map { String($0) }),
                    canonicalList(scenario.behaviorSelections.map(\.rawValue)),
                    canonicalList(scenario.fairnessProfileSelections.map { reference in
                        String(spec.fairnessProfiles.firstIndex(where: { $0.reference == reference }) ?? -1)
                    }),
                    canonicalList(scenario.checkingModeSelections.map(\.rawValue)),
                    canonicalList(scenario.symmetrySelections.map { reference in
                        String(spec.symmetrySets.firstIndex(where: { $0.reference == reference }) ?? -1)
                    }),
                    canonicalList(scenario.viewSelections.map(canonicalExpression)),
                    canonicalList(scenario.postconditionSelections.map {
                        node("postcondition", [$0.name ?? "", canonicalExpression($0.condition), $0.expected.rawValue])
                    })])
            }
            list("validation", scenarios) { $0 }
        }
        if !spec.fairnessProfiles.isEmpty {
            let profiles = spec.fairnessProfiles.map { profile in
                node("fairnessProfile", [profile.name,
                    canonicalList(profile.excludedLabels.map(\.name))])
            }
            list("fairnessProfiles", profiles) { $0 }
        }
        list("formalParameters", formalParameters) { $0 }
        list("actions", spec.actions, canonicalAction)
        let invariants = spec.invariants.map {
            node("invariant", [$0.name, canonicalExpression($0.body)])
        }
        list("invariants", invariants) { $0 }
        list("initialInvariantSelections", spec.initialInvariantSelections) { selected in
            String(spec.invariants.firstIndex(where: { $0.reference == selected }) ?? -1)
        }
        if !spec.reachabilityProperties.isEmpty {
            let reachability = spec.reachabilityProperties.map {
                node("reachable", [$0.name, canonicalExpression($0.body)])
            }
            list("reachability", reachability) { $0 }
        }
        let temporalProperties = spec.temporalProperties.map {
            var fields = [$0.name, canonicalTemporal($0.expr)]
            if !$0.bindings.isEmpty {
                fields.append(node("bindings", $0.bindings.map {
                    node("binding", [$0.name, canonicalExpression($0.domain), canonicalOptional($0.generatedSwiftType)])
                }))
            }
            return node("temporal", fields)
        }
        list("temporal", temporalProperties) { $0 }
        list("fairness", spec.fairness, canonicalFairness)
        let assumption = spec.assumptions.map(\.expression).reduce(nil as StateExpr?) { partial, expression in
            partial.map { .and($0, expression) } ?? expression
        }
        field("assume", canonicalOptional(assumption.map(canonicalExpression)))
        field("checkDeadlock", node("bool", [String(spec.checkDeadlock)]))
        list("extendsModules", spec.extendsModules) { $0.rawValue }
        let constraint = spec.constraints.map(\.expression).reduce(nil as StateExpr?) { partial, expression in
            partial.map { .and($0, expression) } ?? expression
        }
        field("constraint", canonicalOptional(constraint.map(canonicalExpression)))
        let actionConstraint = spec.actionConstraints.map(\.expression).reduce(nil as StateExpr?) { partial, expression in
            partial.map { .and($0, expression) } ?? expression
        }
        field("actionConstraint", canonicalOptional(actionConstraint.map(canonicalExpression)))
        let recursiveFunctions = spec.recursiveFuncs.map {
            node("recursive-function", [$0.name, canonicalList($0.params), canonicalExpression($0.body)])
        }
        list("recursiveFuncs", recursiveFunctions) { $0 }
        let formalOperators = spec.formalOperatorDefinitions.map(canonicalFormalOperatorDefinition)
        list("formalOperators", formalOperators) { $0 }
        list("imports", spec.imports) { imported in
            var nested = CanonicalSpecificationEncoder()
            return nested.encode(imported)
        }
        let importConfigurations = spec.importConfigurations.map { configuration in
            node("import-configuration", [
                configuration.moduleName,
                canonicalList(configuration.replacements.map {
                    node("replacement", [$0.operatorName, $0.definitionName, canonicalExpression($0.expression)])
                })
            ])
        }
        list("importConfigurations", importConfigurations) { $0 }
        let moduleInstances = spec.moduleInstances.map { instance in
            var nested = CanonicalSpecificationEncoder()
            return node("module-instance", [
                instance.name,
                nested.encode(instance.module),
                canonicalList(instance.arguments.map {
                    node("instance-argument", [$0.parameter, canonicalExpression($0.value)])
                })
            ])
        }
        list("moduleInstances", moduleInstances) { $0 }
        let refinements = spec.refinements.map { refinement in
            let target: String
            switch refinement.operator {
            case .spec: target = "spec"
            case .liveSpec: target = "liveSpec"
            case .liveSpecEquals: target = "liveSpecEquals"
            }
            return node("refinement", [
                refinement.name,
                refinement.instance.namespace,
                target,
                canonicalList(refinement.mappings.map {
                    node("refinement-mapping", [$0.target, canonicalExpression($0.source)])
                })
            ])
        }
        list("refinements", refinements) { $0 }
        let generatedInstances = spec.generatedModelInstances.map { instance in
            node("generated-instance", [instance.name, instance.targetModelType,
                canonicalList(instance.fieldBindings.map {
                    node($0.projected ? "projected-bind" : "bind", [$0.fieldName, canonicalExpression($0.source)])
                })])
        }
        list("generatedInstances", generatedInstances) { $0 }
        let generatedRefinements = spec.generatedRefinements.map { refinement in
            node("generated-refinement", [refinement.name, refinement.instanceName, refinement.behavior.rawValue,
                canonicalList(refinement.fieldMappings.map {
                    node("map", [$0.fieldName, canonicalExpression($0.source), $0.projected ? "projected" : "exact"])
                })])
        }
        list("generatedRefinements", generatedRefinements) { $0 }
        let symmetrySets = spec.symmetrySets.map { set in
            let domain: String
            switch set.domain {
            case .finite(let values): domain = node("finite", [canonicalList(values.map(canonicalValue).sorted())])
            case .parameter(let reference): domain = node("parameter", [reference.name])
            case .independentParameters(let first, let second):
                domain = node("independent-parameters", [first.name, second.name])
            }
            return node("symmetry-set", [set.variableName, domain])
        }
        list("symmetrySets", symmetrySets) { $0 }
    }

    private func canonicalVariable(_ variable: NamedVar) -> String {
        return node("variable", [
            variable.name,
            canonicalInitialization(variable.initialization),
            canonicalOptional(variable.generatedSwiftType),
            canonicalOptional(variable.resolvedValueType.map(nativeTypeKey))
        ] + (variable.tlaName.map { [$0] } ?? []))
    }

    private func canonicalInitialization(_ initialization: VariableInitialization) -> String {
        switch initialization {
        case .value(let value): return node("value", [canonicalValue(value)])
        case .expression(let expression): return node("expression", [canonicalExpression(expression)])
        case .memberOf(let set): return node("member-of", [canonicalExpression(set)])
        case .closed(let expression): return node("closed", [canonicalExpression(expression)])
        }
    }

    private func canonicalAction(_ action: NamedAction) -> String {
        return node("action", [
            action.name,
            canonicalActionExpression(action.body, displacedAssignmentTargets: action.displacedAssignmentTargets),
            canonicalList(action.bindings.map {
                node("action-binding", [
                    $0.name,
                    $0.literalMembers.map { canonicalList($0.map(canonicalValue)) }
                        ?? node("domain", [canonicalExpression($0.domain)]),
                    canonicalOptional($0.generatedSwiftType)
                ])
            })
        ])
    }

    private func canonicalValue(_ value: TLAValue) -> String {
        switch value {
        case .int(let value): return node("int", [String(value)])
        case .bool(let value): return node("bool", [String(value)])
        case .string(let value): return node("string", [value])
        case .constant(let value): return node("constant", [value])
        case .set(let values): return node("set", [canonicalList(values.map(canonicalValue).sorted())])
        case .tuple(let values): return node("tuple", [canonicalList(values.map(canonicalValue))])
        case .record(let values):
            return node("record", [canonicalList(values.fields.map {
                node("record-entry", [$0.name, canonicalValue($0.value)])
            })])
        case .function(let values):
            return node("function", [canonicalList(values.map {
                node("function-entry", [canonicalValue($0.key), canonicalValue($0.value)])
            }.sorted())])
        }
    }

    private func canonicalExpression(_ expression: StateExpr) -> String {
        node("expression", [alphaKey(expression)])
    }

    private func canonicalActionExpression(
        _ expression: ActionExpr,
        bindingNames: [String] = [],
        displacedAssignmentTargets: [String: String] = [:]
    ) -> String {
        node("action", [alphaKey(expression, bindingNames: bindingNames,
            preservingEvaluation: preservesActionEvaluation, displacedAssignmentTargets: displacedAssignmentTargets)])
    }

    private func canonicalTemporal(_ expression: TemporalCondition<StateExpr>) -> String {
        node("temporal", [alphaKey(expression)])
    }

    private func canonicalFairness(_ value: FairnessCondition) -> String {
        switch value {
        case .projected(let condition, let projection):
            return node("projectedFairness", [canonicalFairness(condition), alphaKey(projection)])
        case .weakFairness(let action): return node("weakFairness", [action])
        case .strongFairness(let action): return node("strongFairness", [action])
        case .weakFairnessNextPreserving(let value): return node("weakFairnessNextPreserving", [alphaKey(value)])
        case .weakFairnessNext: return node("weakFairnessNext", [])
        case .strongFairnessNext: return node("strongFairnessNext", [])
        case .weakFairnessActionCall(let action): return node("weakFairnessActionCall", [canonicalActionCall(action)])
        case .strongFairnessActionCall(let action): return node("strongFairnessActionCall", [canonicalActionCall(action)])
        case .weakFairnessEachAction(let action): return node("weakFairnessEachAction", [action])
        case .strongFairnessEachAction(let action): return node("strongFairnessEachAction", [action])
        case .weakFairnessActionGroup(let actions): return node("weakFairnessActionGroup", actions)
        case .strongFairnessActionGroup(let actions): return node("strongFairnessActionGroup", actions)
        case .weakFairnessEachActionGroup(let actions): return node("weakFairnessEachActionGroup", actions)
        case .strongFairnessEachActionGroup(let actions): return node("strongFairnessEachActionGroup", actions)
        }
    }

    private func canonicalFormalOperatorDefinition(_ definition: FormalOperatorDefinition) -> String {
        var next = 0
        var environment: [String: String] = [:]
        let parameters = definition.parameters.map { parameter -> String in
            let (canonical, extended) = fresh(parameter.name, environment: environment, next: &next)
            environment = extended
            switch parameter {
            case .value(_, let typeName):
                let signature = typeName.map { [canonicalOptional($0)] } ?? []
                return node("valueParameter", [canonical] + signature)
            case .operator(_, let arity):
                return node("operatorParameter", [canonical, String(arity)])
            }
        }
        let tag = definition.evaluatesArgumentsEagerly ? "swift-operator-definition" : "operator-definition"
        return node(tag, [
            definition.name,
            canonicalList(parameters),
            node("expression", [stateKey(definition.body, environment: environment, next: &next)])
        ])
    }
    private func canonicalActionCall(_ value: FormalActionCall) -> String { node("actionCall", [value.name, canonicalList(value.arguments.map(canonicalValue))]) }
    private func canonicalList(_ values: [String]) -> String { node("list", values) }
    private func canonicalOptional(_ value: String?) -> String {
        value.map { node("some", [$0]) } ?? node("none", [])
    }
    private func node(_ tag: String, _ fields: [String]) -> String {
        ([tag, String(fields.count)] + fields).map { "\($0.utf8.count):\($0)" }.joined()
    }
}

extension CompiledProgram {
    package func renderAuthoredPlusCal(
        declarations rendered: RenderedModule, fairnessProfile: CompiledFairnessProfile? = nil
    ) throws -> TLAModuleSource? {
        guard let authoredAlgorithm else { return nil }
        // PlusCal's translated program and declarations use mathematical integers.
        let declarations = try rendered.source.declaresConfiguredInt64
            ? renderModule(named: moduleName, owningRoot: moduleName, structuralPath: [], reserving: [],
                allowConfiguredIntegers: false)
            : rendered
        for function in functions {
            var pending = [function.body] + (function.domainGuard.map { [$0] } ?? [])
            while let expression = pending.popLast() {
                if case .enabledAction = expression.operation {
                    throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .rendering,
                        path: "export.plusCal.helpers", expected: "a helper independent of translated action names",
                        actual: "a helper queries action enabledness",
                        nextSafeAction: "Resolve enabledness against the authored PlusCal translation before exporting this helper.")
                }
                pending.append(contentsOf: expression.children)
            }
        }
        var metadata = moduleMetadata
        metadata.modelValueNames = exportedModelValueNames
        var renderer = CompiledTLARenderer(moduleName: declarations.moduleName,
            reservedNames: metadata.modelValueNames.union(metadata.modelValueSymbols.values).union(metadata.constants.map(\.name)),
            layout: layout, bindings: .init(binders: binderNames), operators: .init(),
            actions: behavior.actions, functions: functions, enums: enums, moduleNames: declarations.moduleNames,
            parameterDomains: behavior.parameterDomains, modelValueSymbols: metadata.modelValueSymbols)
        // The declarations were rendered with these names; the helpers and the algorithm must call the same ones.
        let exported = exportedFunctions
        renderer.functionNames = exported.names
        renderer.functionsWithoutDefinition = exported.withoutDefinition
        let defineSection = try stateReadingFunctionOrder()
        renderer.functionsReadingStateByName = Set(defineSection)
        renderer.operatorParameters = operatorParameters
        renderer.localDefinitions = try localDefinitionPlacement(exported)
        let constants = metadata.constants.sorted { $0.name < $1.name }.map {
            "ASSUME \($0.name) = \(RenderedSpecification.renamingModelValues($0.value, names: metadata.modelValueSymbols))"
        }
        // An instance called by name is declared before the definitions that call it.
        let instances = try instancesCalledByName(exported).map(renderer.importedInstance)
        let prelude = try constants + instances.map(\.text) + renderer.resolvedFunctionDefinitions(excluding: Set(defineSection))
            + formalModuleReplacements.map(renderer.formalModuleReplacement) + renderer.assumptions(behavior)
        let define = try defineSection.filter {
            !exported.withoutDefinition.contains($0) && renderer.localDefinitions.captures[$0] == nil
        }.map(renderer.resolvedFunctionDefinition)
        let selectedAlgorithm = fairnessProfile.map { authoredAlgorithm.selecting($0, layout: layout) }
            ?? authoredAlgorithm
        let views = try behavior.validationViews.map { "__SwiftTLAView\($0.index) == \(try renderer.state($0.expression))" }
        let typeInvariant = try typeOK(configuredIntegers: false)
        let postconditions = try behavior.validationScenarios.compactMap { scenario in
            try scenario.postcondition.map {
                "\(scenario.postconditionName!) == \(try renderer.state($0))"
            }
        }
        let initialSelection = try plusCalInitialSelectionNames.map { names in
            guard let selected = declarations.selectedInitialPredicates else {
                throw PlusCalTranslationSection.invalidInitialSelection()
            }
            var predicates = declarations.ordinaryInitialPredicates
            if let index = layout.variables.firstIndex(where: { $0.declaration.origin == .programCounter }) {
                predicates[index] = try .text(authoredAlgorithm.initialControl(for: layout.variables[index].id, renderer: renderer))
            }
            return PlusCalTranslationSection.InitialSelection(names: names, specification: layout.specificationName,
                ordinaryPredicates: predicates, selectedPredicates: selected)
        }
        let module = try metadata.authoredPlusCalModule(algorithm: selectedAlgorithm,
            layout: layout, declarations: declarations,
            prelude: prelude, define: define,
            postTranslation: declarations.instances.map(\.text) + views + postconditions + (typeInvariant.map { [$0.definition] } ?? []),
            parameterNames: layout.parameters.map { binderNames[$0.binder]! },
            requiredModules: requiredStandardModules.union(typeInvariant?.modules ?? []), fairnessProfile: fairnessProfile,
            initialSelection: initialSelection)
        return try AlgorithmPlusCalRenderer(module: module, formalRenderer: renderer).render()
    }

    var plusCalInitialSelectionNames: PlusCalInitialSelectionNames? {
        guard authoredAlgorithm != nil, behavior.initialInvariant != nil else { return nil }
        let reserved = occupiedNames.union(exportedFunctions.names.values)
        func available(_ prefix: String) -> String {
            var name = prefix
            while reserved.contains(name) { name += "_" }
            return name
        }
        return .init(initial: available("__SwiftTLASelectedInit"), specification: available("__SwiftTLASelectedSpec"))
    }

    package func renderModule() throws -> RenderedModule {
        // A module of definitions alone gives TLC nothing to check; it reaches TLA+ as an import of a model.
        guard !layout.variables.isEmpty || !behavior.actions.isEmpty || !behavior.invariants.isEmpty
                || !behavior.reachabilityProperties.isEmpty || !behavior.temporalProperties.isEmpty
                || behavior.assume != nil || authoredAlgorithm != nil else {
            throw CompilationDiagnostic(code: .rootWithoutBehavior, stage: .rendering,
                path: "export.\(moduleName)", expected: "a model with state, actions, properties or assumptions",
                actual: "a module that declares only definitions",
                nextSafeAction: "Export the model that imports this module; its definitions are written where the model uses them.")
        }
        return try renderModule(named: moduleName, owningRoot: moduleName, structuralPath: [], reserving: [])
    }

    package func renderGeneratedModelValue(_ value: CompiledStateQuery) throws -> String {
        try generatedModelOperand(value).description
    }

    func generatedModelOperand(_ value: CompiledStateQuery) throws -> TLAExpressionSource {
        // A mapping is written into the module that renderModule produced, so it calls the same function names.
        try expressionRenderer(exportedFunctions).stateSource(value.expression)
    }

    /// A renderer for one expression of this program, without the options of a whole module.
    private func expressionRenderer(_ exported: ExportedFunctions) -> CompiledTLARenderer {
        let moduleNames = moduleImports.names(for: moduleMetadata.imports,
            rootName: moduleName, namespace: false, configured: !formalModuleReplacements.isEmpty, reserving: [])
        var renderer = CompiledTLARenderer(moduleName: moduleNames[moduleMetadata.name]!,
            reservedNames: exportedModelValueNames.union(moduleMetadata.modelValueSymbols.values).union(moduleMetadata.constants.map(\.name)),
            layout: layout, bindings: .init(binders: binderNames), operators: .init(),
            actions: behavior.actions, functions: functions, enums: enums, moduleNames: moduleNames,
            parameterDomains: behavior.parameterDomains, modelValueSymbols: moduleMetadata.modelValueSymbols)
        renderer.functionNames = exported.names
        renderer.functionsWithoutDefinition = exported.withoutDefinition
        renderer.functionsReadingStateByName = functionsReadingStateByName
        renderer.operatorParameters = operatorParameters
        return renderer
    }

    /// The names that the module declares at its top level before any resolved function is named.
    var declaredNames: Set<String> {
        var reserved = Set(layout.declarations.filter { $0.kind != .variable }.map(\.name))
            .union(layout.variables.map(\.formalName)).union(layout.properties.map(\.formalName))
        reserved.formUnion(moduleMetadata.constants.map(\.name))
        reserved.formUnion(layout.parameters.map { $0.reference.name })
        reserved.formUnion(typeParameters)
        reserved.formUnion(layout.moduleInstances.map(\.namespace))
        reserved.formUnion(refinements.map(\.name))
        reserved.formUnion(generatedRefinements.map(\.name))
        reserved.formUnion(generatedRefinements.map(\.instanceName))
        reserved.formUnion(["Init", "Next", "Spec", "vars", "StateConstraint", "ActionConstraint", "Terminating"])
        return reserved
    }

    /// Every name that the export declares or binds, apart from the names of resolved functions.
    /// A local operator's name was unique only in its LET; as a top-level definition it must meet none of these.
    /// Names that the export generates start with an underscore, which a function name never does.
    private var occupiedNames: Set<String> {
        let modules = moduleImports.names(for: moduleMetadata.imports, rootName: moduleName, namespace: false,
            configured: !formalModuleReplacements.isEmpty, reserving: [])
        return declaredNames.union(binderNames.values).union(layout.actions.map(\.renderedName))
            .union(exportedModelValueNames).union(moduleMetadata.modelValueSymbols.values)
            .union(behavior.fairnessProfiles.map(\.operatorName))
            .union(moduleMetadata.symmetrySets.map { "Symm\($0.variableName)" })
            .union(behavior.validationScenarios.compactMap(\.postconditionName))
            .union(modules.values).union([moduleName, layout.specificationName])
    }

    /// How the export writes the resolved functions.
    struct ExportedFunctions {
        /// The author's name of a function. A function without an entry has a generated name.
        var names: [ResolvedFunctionID: String] = [:]
        /// Instances that are called under the shared name and have no definition of their own.
        var withoutDefinition: Set<ResolvedFunctionID> = []
    }

    /// The exported name of each function, decided once for every module rendered from this program.
    ///
    /// Several functions with one author's name (instances of one definition, or of local operators that
    /// have the same name) are written as one definition under that name when the text of every one is the
    /// same. All such names are merged at once, so that functions which call each other compare equal; a name
    /// whose functions differ is taken out and the rest is compared again. The text is rendered without the
    /// options that differ between the root module, the PlusCal module and a refinement mapping. Those
    /// options do not change a value, so functions that are equal here define the same operator in each of
    /// those modules. Functions that share a name and differ in text keep a generated name each.
    var exportedFunctions: ExportedFunctions {
        var result = importedFunctionsByName
        if let plan = operatorParameters {
            // An enclosed local is written in its owner's LET, under its local name where no top-level name has it.
            let others = { (names: [ResolvedFunctionID: String]) in names.filter { plan.owners[$0.key] == nil }.values }
            let taken = occupiedNames.union(others(authoredFunctionNames)).union(others(localFunctionNames))
                .union(others(specializedFunctionNames))
            for (id, name) in plan.localNames {
                var candidate = name
                while taken.contains(candidate) { candidate += "_" }
                result.names[id] = candidate
            }
        }
        var instances: [String: [ResolvedFunctionID]] = [:]
        for (id, name) in authoredFunctionNames { instances[name, default: []].append(id) }
        if !localFunctionNames.isEmpty {
            let occupied = occupiedNames
            for (id, name) in localFunctionNames where !occupied.contains(name) {
                instances[name, default: []].append(id)
            }
        }
        for (name, ids) in instances where ids.count == 1 { result.names[ids[0]] = name }
        var merged = instances.filter { $0.value.count > 1 }.mapValues { $0.sorted { $0.ordinal < $1.ordinal } }
        while !merged.isEmpty {
            var candidate = result
            for (name, ids) in merged {
                for id in ids { candidate.names[id] = name }
            }
            let renderer = expressionRenderer(candidate)
            let differing = merged.filter { _, ids in
                // An instance that cannot be rendered here keeps its own definition.
                guard let texts = try? ids.map(renderer.resolvedFunctionDefinition) else { return true }
                return Set(texts).count != 1
            }
            guard !differing.isEmpty else {
                result = candidate
                for ids in merged.values { result.withoutDefinition.formUnion(ids.dropFirst()) }
                break
            }
            for name in differing.keys { merged[name] = nil }
        }
        // Copies of one imported operator with operator parameters differ only in their callbacks, which the export
        // writes at each call; copies with the same text are one definition.
        var aliases: [ResolvedFunctionID: ResolvedFunctionID] = [:]
        if let plan = operatorParameters {
            let copies = Dictionary(grouping: specializedFunctionNames.filter {
                plan.signatures[$0.key] != nil && result.names[$0.key] == nil
            }, by: \.value).mapValues { $0.map(\.key).sorted { $0.ordinal < $1.ordinal } }.filter { $0.value.count > 1 }
            if !copies.isEmpty {
                var candidate = result
                for (name, ids) in copies { for id in ids { candidate.names[id] = name } }
                let renderer = expressionRenderer(candidate)
                for ids in copies.values {
                    guard let texts = try? ids.map(renderer.resolvedFunctionDefinition), Set(texts).count == 1 else { continue }
                    for id in ids.dropFirst() {
                        aliases[id] = ids[0]
                        result.withoutDefinition.insert(id)
                    }
                }
            }
        }
        // Instances of one name whose texts differ keep the author's name with a numeric suffix, in resolution order;
        // so does each copy of an imported operator that is not called by its own name.
        var separate = instances.filter { _, ids in ids.contains { result.names[$0] == nil } }
        for (id, name) in specializedFunctionNames where result.names[id] == nil && aliases[id] == nil {
            separate[name, default: []].append(id)
        }
        if !separate.isEmpty {
            // An author's own name is declared; every other name in the module stays taken.
            var taken = occupiedNames.subtracting(instances.keys.filter { separate[$0] != nil })
                .union(result.names.values)
                .union(instances.keys.filter { separate[$0] == nil })
                .union(layout.controlLocations.map(\.formalName)).union(layout.procedures.map(\.name))
            for (name, ids) in separate.sorted(by: { $0.key < $1.key }) {
                var suffix = 0
                for id in ids.sorted(by: { $0.ordinal < $1.ordinal }) where result.names[id] == nil {
                    var candidate = suffix == 0 ? name : "\(name)_\(suffix)"
                    while taken.contains(candidate) || moduleImports.module(declaring: candidate) != nil {
                        suffix += 1
                        candidate = "\(name)_\(suffix)"
                    }
                    result.names[id] = candidate
                    taken.insert(candidate)
                    suffix += 1
                }
            }
        }
        for (copy, first) in aliases { result.names[copy] = result.names[first] }
        return result
    }

    /// The typed copies of imported operators that the export replaces by a call to the operator by name.
    ///
    /// The root module calls `Name(...)` (an operator of a module it extends) or `Instance!Name(...)` instead of
    /// its own copy when the copy's definition line, rendered with every such copy under its imported name, is
    /// the same text as the imported operator's linked definition: the module's own text with the instance's
    /// substitutions applied. TLC then evaluates the module's text, which is the same expression. A copy whose
    /// text differs (a typed choice, a value the type checker specialised, a call that keeps a generated name)
    /// stays a definition of the root; the comparison is repeated without it until nothing changes, so that
    /// copies which call each other are replaced only together. Not replaced: copies with a capture or a
    /// callback, copies that take the state as parameters, operators of a configured module or of a module
    /// with a CommunityModules name, and instances with a substitution that calls a definition or binds a
    /// name. In a model with a PlusCal algorithm both modules write the same calls; the PlusCal module writes
    /// the INSTANCE lines in its prelude, before the algorithm declares the variables, so there an instance
    /// whose substitution reads a state variable, or whose name the PlusCal translator declares, keeps copies.
    var importedFunctionsByName: ExportedFunctions {
        guard !importedFunctionDefinitions.isEmpty else { return .init() }
        let readingByName = functionsReadingStateByName
        let translatorNames = plusCalTranslatorNames
        var candidates = importedFunctionDefinitions.filter { id, definition in
            (definition.instance.map { instance in
                guard let imported = importedInstances[instance] else { return false }
                return authoredAlgorithm == nil
                    || (!imported.readsState && !translatorNames.contains(imported.formalName))
            } ?? true)
                && (readingByName.contains(id) || !readsState(id))
        }
        while !candidates.isEmpty {
            var exported = ExportedFunctions()
            for (id, definition) in candidates {
                exported.names[id] = definition.name
                exported.withoutDefinition.insert(id)
            }
            let renderer = expressionRenderer(exported)
            let differing = candidates.filter { id, definition in
                (try? renderer.resolvedFunctionDefinition(id)) != definition.text
            }
            guard !differing.isEmpty else { return exported }
            for id in differing.keys { candidates[id] = nil }
        }
        return .init()
    }

    /// The names that the PlusCal translator declares beside the model's definitions.
    private var plusCalTranslatorNames: Set<String> {
        guard let authoredAlgorithm else { return [] }
        return Set(["pc", "stack", "self", "ProcSet", "Init", "Next", "Spec", "vars", "Termination",
            "defaultInitValue", "Done", "Error", authoredAlgorithm.name]
            + authoredAlgorithm.processes.map(\.name) + layout.controlLocations.map(\.formalName)
            + layout.procedures.map(\.name) + layout.variables.map(\.formalName))
    }

    /// The named instances that the export calls by name, in declaration order.
    func instancesCalledByName(_ exported: ExportedFunctions) -> [ImportedInstance] {
        // A copy written under its own (suffixed) name calls nothing by name; only the operator's own name does.
        let used = Set(exported.names.compactMap { id, name -> ModuleInstanceID? in
            guard let definition = importedFunctionDefinitions[id], definition.name == name else { return nil }
            return definition.instance
        })
        return layout.moduleInstances.filter { used.contains($0.id) }.compactMap { importedInstances[$0.id] }
    }

    /// The functions whose exported definition reads the state variables by name, as the author wrote it.
    ///
    /// A function keeps the state it reads as explicit parameters when a call to it can be written against
    /// substituted state: the initial-state failure predicates name the candidate value of each earlier
    /// variable, in every initializer and in the invariant selected for the initial states. The PlusCal
    /// module declares its definitions before the algorithm's variables, so in a model with an algorithm only
    /// the functions in its `define` section can read state by name.
    var functionsReadingStateByName: Set<ResolvedFunctionID> {
        do {
            return Set(try stateReadingFunctionOrder())
        } catch {
            preconditionFailure("A closure search over the call graph failed on a numbered graph: \(error)")
        }
    }

    /// In an authored algorithm this is the ordered `define` section. Its functions are nonrecursive,
    /// are unreachable from functions outside the section, and are not called with substituted initial state.
    private func stateReadingFunctionOrder() throws -> [ResolvedFunctionID] {
        var roots = behavior.initializations.map { initialization -> CompiledExpression in
            switch initialization.initialization {
            case .value(let expression), .memberOf(let expression): expression
            }
        }
        if let selected = behavior.initialInvariant {
            roots += behavior.invariants.filter { $0.id == selected }.map(\.predicate.expression)
        }
        // The export graph numbers functions from one and visits direct callees in ordinal order.
        let callees = functions.map { $0.callees.map { $0.ordinal + 1 }.sorted() }
        let substituted = try ExportGraph.reached(successors: callees,
            from: ResolvedFunction.calledFunctions(in: roots).map { $0.ordinal + 1 })
        let candidates = functions.indices.filter { !substituted[$0] }
        if authoredAlgorithm == nil {
            return candidates.map(ResolvedFunctionID.init(ordinal:))
        }
        let defined = Set(candidates.filter { plusCalDefineFunctions.contains(.init(ordinal: $0)) }.map { $0 + 1 })
        return try ExportGraph.defineSection(callees: callees, defined: defined)
            .map { ResolvedFunctionID(ordinal: $0 - 1) }
    }

    var exportedModelValueNames: Set<String> {
        refinements.reduce(moduleMetadata.modelValueNames.union(CompiledValue.modelValueNames(
            in: moduleMetadata.constants.map { CompiledValue(formal: $0.value) }))) {
            $0.union($1.abstract.exportedModelValueNames)
        }
    }

    private func renderModule(
        named name: String, owningRoot: String, structuralPath: [String],
        reserving reservedModuleNames: Set<String>, allowConfiguredIntegers: Bool = true
    ) throws -> RenderedModule {
        guard moduleMetadata.formalParameters.isEmpty else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .rendering,
                path: "export.\(moduleMetadata.name)", expected: "a resolved standalone module",
                actual: "formal parameters need resolved module bindings",
                nextSafeAction: "Resolve the complete module closure before typed export.")
        }
        var metadata = moduleMetadata
        let exported = exportedFunctions
        let calledInstances = instancesCalledByName(exported)
        // A module reached through a named instance is in the bundle only when the root calls it by name.
        var directImports = metadata.imports
        for instance in calledInstances where !directImports.contains(instance.module) {
            directImports.append(instance.module)
        }
        let moduleNames = moduleImports.names(for: directImports,
            rootName: name, namespace: !structuralPath.isEmpty, configured: !formalModuleReplacements.isEmpty,
            reserving: reservedModuleNames)
        metadata.name = moduleNames[moduleMetadata.name]!
        metadata.typeParameters = typeParameters
        let renderedName = metadata.name
        let renderedOwner = structuralPath.isEmpty ? renderedName : owningRoot
        var replacements = formalModuleReplacements.map { $0.configuration(moduleNames: moduleNames) }
            + moduleImports.replacements(for: metadata.imports, moduleNames: moduleNames)
        let modelValues = exportedModelValueNames
        var reserved = declaredNames
        for value in modelValues.subtracting(metadata.modelValueNames).sorted() where reserved.contains(value) {
            guard metadata.constants.contains(where: { $0.name == value && $0.value == .constant(value) }) else {
                throw CompilationDiagnostic(code: .invalidFormalDeclaration, stage: .rendering,
                    path: "export.\(name).modelValues", expected: "a model value distinct from module declarations",
                    actual: "imported model value '\(value)' conflicts with a declared symbol",
                    nextSafeAction: "Rename the model value or the conflicting declaration.")
            }
        }
        metadata.modelValueNames = modelValues
        // Generated operators and their locals must not take a name that a resolved function now carries.
        reserved.formUnion(exported.names.values)
        var renderer = CompiledTLARenderer(moduleName: renderedName,
            reservedNames: metadata.modelValueNames.union(metadata.modelValueSymbols.values).union(metadata.constants.map(\.name)),
            layout: layout, bindings: .init(binders: binderNames), operators: .init(),
            actions: behavior.actions, functions: functions, enums: enums, moduleNames: moduleNames,
            parameterDomains: behavior.parameterDomains, modelValueSymbols: metadata.modelValueSymbols,
            // A by-name operand can be evaluated fewer times by record-set membership.
            groupTotalRecordFields: structuralPath.isEmpty && directImports.isEmpty && refinements.isEmpty
                && formalModuleReplacements.isEmpty && metadata.symmetrySets.isEmpty
                && requiredStandardModules.union(metadata.extendsModules).isSubset(of: [.integers, .naturals, .finiteSets, .sequences]))
        renderer.functionNames = exported.names
        renderer.functionsWithoutDefinition = exported.withoutDefinition
        renderer.functionsReadingStateByName = functionsReadingStateByName
        renderer.operatorParameters = operatorParameters
        renderer.localDefinitions = try localDefinitionPlacement(exported)
        // A generated refinement's mappings are written into this module after it is rendered
        // (`renderGeneratedModelValue`), so a fold there calls this module's FoldRight.
        if generatedRefinements.contains(where: { ($0.parameters + $0.state).contains { $0.value.expression.containsFold } }) {
            renderer.declareFoldRight()
        }
        if structuralPath.isEmpty, allowConfiguredIntegers, let arithmetic = configuredInt64Arithmetic {
            let occupied = reserved.union(binderNames.values).union(modelValues)
                .union(layout.actions.map(\.renderedName)).union(moduleNames.values)
            var prefix = "__\(renderedName)_Int64"
            while occupied.contains(where: { $0.hasPrefix(prefix) }) { prefix += "_" }
            renderer.configuredInt64 = ConfiguredInt64(prefix: prefix, extendedArithmetic: arithmetic)
        }
        try renderer.install(expressionOutlining, reserving: reserved.union(modelValues)
            .union(metadata.modelValueSymbols.values).union(binderNames.values)
            .union(layout.actions.map(\.renderedName)).union(moduleNames.values))
        if directImports.isEmpty && formalModuleReplacements.isEmpty && renderer.configuredInt64 == nil {
            renderer.shapeOperators = ShapeOperators(reserving: reserved.union(modelValues)
                .union(metadata.modelValueSymbols.values).union(binderNames.values)
                .union(layout.actions.map(\.renderedName)).union(moduleNames.values))
        }
        var imports: [TLAModuleFile] = []
        var ownership: [TLAModuleBundle.OwnershipEntry] = []
        var dependencies: [TLAModuleBundle.ModuleDependency] = []
        var instances: [TLAModuleSource.Section] = []
        var renderedRefinements: [String] = []
        var nestedModuleNames = Set(moduleImports.modules.map { $0.metadata.name })
            .union(moduleNames.values).union(reservedModuleNames)
        for refinement in refinements {
            guard let instance = layout.moduleInstances.first(where: { $0.id == refinement.instance }) else {
                throw CompilationDiagnostic(code: .unresolvedRefinementInstance, stage: .rendering,
                    path: "export.\(name).refinements.\(refinement.name)", expected: "a resolved module-instance identity",
                    actual: "missing instance", nextSafeAction: "Resolve the refinement instance before typed export.")
            }
            guard refinement.operator == .spec else {
                throw CompilationDiagnostic(code: .unsupportedRefinementTarget, stage: .rendering,
                    path: "export.\(name).refinements.\(refinement.name)", expected: "a resolved specification target",
                    actual: "\(refinement.operator)", nextSafeAction: "Resolve the target behavior before typed export.")
            }
            // The abstract module is written from its typed program, which holds only what its behaviour uses.
            // A module without a behaviour has no `Spec` there, so `Instance!Spec` would name nothing.
            guard !refinement.abstract.layout.variables.isEmpty || !refinement.abstract.behavior.actions.isEmpty else {
                throw CompilationDiagnostic(code: .unsupportedRefinementTarget, stage: .rendering,
                    path: "export.\(name).refinements.\(refinement.name)", expected: "an abstract module with a behaviour",
                    actual: "the abstract module declares no variables or actions",
                    nextSafeAction: "Refine a module that declares its state and actions, or check the formula as a property.")
            }
            let importedName = "\(renderedName)__Refinement\(instance.id.ordinal)"
            let path = structuralPath + [instance.namespace]
            let abstract = try refinement.abstract.renderModule(named: importedName, owningRoot: renderedOwner,
                structuralPath: path, reserving: nestedModuleNames)
            nestedModuleNames.insert(abstract.moduleName)
            nestedModuleNames.formUnion(abstract.imports.map(\.name))
            guard refinement.abstract.layout.variables.count == refinement.variableMappings.count else {
                throw CompilationDiagnostic(code: .incompleteRefinementMapping, stage: .rendering,
                    path: "export.\(name).refinements.\(refinement.name)", expected: "one resolved mapping per abstract variable",
                    actual: "mapping count differs", nextSafeAction: "Resolve all variable mappings before typed export.")
            }
            var mappings = try zip(refinement.abstract.layout.variables, refinement.variableMappings).map {
                try ($0.formalName, renderer.stateSource($1.expression))
            }
            for parameter in refinement.abstract.layout.parameters {
                guard let concrete = layout.parameters.first(where: { $0.reference == parameter.reference }),
                      let abstractName = refinement.abstract.binderNames[parameter.binder] else {
                    throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .rendering,
                        path: "export.\(name).refinements.\(refinement.name).parameters",
                        expected: "a concrete parameter with the same resolved identity",
                        actual: "unbound abstract parameter \(parameter.reference.name)",
                        nextSafeAction: "Map the abstract configuration to a concrete model parameter.")
                }
                mappings.append((abstractName, .reference(try renderer.binderName(concrete.binder))))
            }
            let constants = refinement.abstract.moduleMetadata.constants
            mappings += constants.map { ($0.name, .literal($0.value)) }
            mappings += refinement.abstract.exportedModelValueNames.subtracting(constants.map(\.name)).sorted()
                .map { ($0, .reference($0)) }
            let declaration = try TLAModuleSource.Section.instance(instance.formalName, of: abstract.moduleName,
                bindings: mappings)
            instances.append(declaration)
            for (offset, replacement) in abstract.moduleReplacements.enumerated() {
                let forwarded = "\(abstract.moduleName)__Configuration\(offset)"
                instances.append(try declaration.forwarding(replacement.definitionName, as: forwarded,
                    through: instance.formalName))
                replacements.append(.init(moduleName: replacement.moduleName,
                    operatorName: replacement.operatorName, definitionName: forwarded))
            }
            renderedRefinements.append("\(refinement.name) == \(instance.formalName)!Spec")
            imports.append(.init(name: abstract.moduleName, tla: abstract.renderedModuleSource))
            imports += abstract.imports
            ownership.append(.init(moduleName: abstract.moduleName, owningRoot: renderedOwner, structuralPath: path))
            ownership += abstract.importedOwnership
            dependencies.append(.init(importingModule: renderedName, importedModule: abstract.moduleName, structuralPath: path))
            dependencies += abstract.dependencies
        }
        var uniqueReplacements: [TLCModuleReplacement] = []
        for replacement in replacements {
            if let existing = uniqueReplacements.first(where: {
                $0.moduleName == replacement.moduleName && $0.operatorName == replacement.operatorName
            }) {
                guard existing == replacement else {
                    throw CompilationDiagnostic(code: .duplicateFormalModuleReplacement, stage: .rendering,
                        path: "export.\(name).configuration.\(replacement.moduleName).\(replacement.operatorName)",
                        expected: "one replacement for each exported module operator",
                        actual: "conflicting configuration definitions",
                        nextSafeAction: "Resolve each configured module instance into a distinct export scope.")
                }
            } else {
                uniqueReplacements.append(replacement)
            }
        }
        replacements = uniqueReplacements
        let instanceLines = try calledInstances.map(renderer.importedInstance)
        // The root module states the types of its state variables, just before its assumptions; a module it
        // instances does not repeat them.
        let typeInvariant = structuralPath.isEmpty ? try typeOK(configuredIntegers: renderer.configuredInt64 != nil) : nil
        var result = try metadata.assembleModule(behavior: behavior, renderer: renderer,
            definitions: [], definitionsBeforeInstances: instanceLines + (typeInvariant.map { [.rendered($0.definition)] } ?? []),
            definitionsAfterInstances: [], instances: instances,
            recursiveFunctions: renderer.resolvedFunctionDefinitions(), renderedRefinements: renderedRefinements,
            renderedFormalModuleReplacements: formalModuleReplacements.map(renderer.formalModuleReplacement),
            configuration: metadata.tlcConfiguration(specificationName: layout.specificationName, behavior: behavior, replacements: replacements,
                refinementNames: refinements.map(\.name), hasState: !layout.variables.isEmpty)
                .includingIntrinsicInvariant(typeInvariant?.name),
            requiredStandardModules: requiredStandardModules.union(typeInvariant?.modules ?? []),
            importedNames: metadata.imports.map { moduleNames[$0] ?? $0 }, instancesAfterBehavior: true)
        result.moduleReplacements = replacements
        result.imports = imports
        result.importedOwnership = ownership
        result.dependencies = dependencies
        try moduleImports.append(to: &result, directImports: directImports, moduleNames: moduleNames,
            rootName: renderedName, owningRoot: renderedOwner, structuralPath: structuralPath)
        var uniqueImports: [TLAModuleFile] = []
        for imported in result.imports {
            if let existing = uniqueImports.first(where: { $0.name == imported.name }) {
                guard existing == imported else {
                    throw CompilationDiagnostic(code: .conflictingFormalModuleSource, stage: .rendering,
                        path: "export.\(name).imports.\(imported.name)",
                        expected: "one compiled source per module name", actual: "different imported module bodies",
                        nextSafeAction: "Give distinct formal modules distinct names.")
                }
            } else {
                uniqueImports.append(imported)
            }
        }
        result.imports = uniqueImports
        var owned: Set<String> = []
        result.importedOwnership = result.importedOwnership.filter { owned.insert($0.moduleName).inserted }
        return result
    }
}

private extension CompiledModuleMetadata {
    /// The text of an imported module. An imported module has no model of its own, so it is written from its
    /// lowered semantics as the author wrote it; the root that imports it is written from its typed program.
    func renderImportedModule(_ module: CompiledModule, moduleNames: [String: String]) throws -> RenderedModule {
        var metadata = self
        metadata.name = moduleNames[name] ?? name
        metadata.imports = imports.map { moduleNames[$0] ?? $0 }
        return try metadata.renderImportedModuleContents(module, moduleNames: moduleNames)
    }

    private func renderImportedModuleContents(_ module: CompiledModule, moduleNames: [String: String]) throws -> RenderedModule {
        let layout = module.layout
        guard layout.parameters.isEmpty else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .lowering,
                path: "export.\(name).parameters",
                expected: "an imported module without model parameters",
                actual: "an imported module's text has no model parameter bindings",
                nextSafeAction: "Declare the parameters on the model that imports the module.")
        }
        let bindings = module.bindings
        let semantics = module.semantics
        let refinements = module.refinements
        let requiredStandardModules = module.requiredStandardModules
        let renderer = CompiledTLARenderer(moduleName: name,
            reservedNames: modelValueNames.union(modelValueSymbols.values)
                .union(constants.map(\.name)).union(formalParameters.map(\.name)),
            layout: layout, bindings: bindings,
            operators: semantics.operators, actions: semantics.behavior.actions, functions: [], moduleNames: moduleNames,
            parameterDomains: semantics.behavior.parameterDomains, modelValueSymbols: modelValueSymbols)
        let definitionIDs = semantics.operators.formalDefinitionIDs.prefix(formalDefinitionCount)
        let definitions = try definitionIDs.map(renderer.formalDefinition)
        let formalRecursion = try renderer.formalRecursionDeclarations(definitionIDs)
        let instances = try semantics.moduleInstances.map(renderer.moduleInstance)
        let renderedRefinements = try refinements.map(renderer.refinement)
        let renderedFormalModuleReplacements = try semantics.formalModuleReplacements.map(renderer.formalModuleReplacement)
        let recursiveFunctions = try semantics.operators.recursiveFunctionIDs.prefix(recursiveFunctionCount).flatMap { id in
            let function = try renderer.recursiveFunction(id)
            return [function.declaration, function.body]
        }
        var behavior = semantics.behavior
        behavior.outlineGuards()
        return try assembleModule(behavior: behavior, renderer: renderer,
            definitions: definitions,
            definitionsBeforeInstances: (formalRecursion + module.definitionsBeforeInstances.map { definitions[$0] })
                .map(TLAModuleSource.Section.rendered),
            definitionsAfterInstances: module.definitionsAfterInstances.map { definitions[$0] },
            instances: instances, recursiveFunctions: recursiveFunctions,
            renderedRefinements: renderedRefinements,
            renderedFormalModuleReplacements: renderedFormalModuleReplacements,
            configuration: tlcConfiguration(specificationName: layout.specificationName, behavior: semantics.behavior,
                replacements: semantics.formalModuleReplacements.map { $0.configuration(moduleNames: moduleNames) },
                refinementNames: refinements.map(\.name), hasState: !layout.variables.isEmpty),
            requiredStandardModules: requiredStandardModules, importedNames: imports)
    }

    func assembleModule(
        behavior: CompiledBehavior, renderer: CompiledTLARenderer,
        definitions: [String], definitionsBeforeInstances: [TLAModuleSource.Section], definitionsAfterInstances: [String],
        instances: [TLAModuleSource.Section], recursiveFunctions: [String], renderedRefinements: [String],
        renderedFormalModuleReplacements: [String], configuration: TLCConfiguration,
        requiredStandardModules: Set<StandardModule>, importedNames: [String], instancesAfterBehavior: Bool = false
    ) throws -> RenderedModule {
        let layout = renderer.layout
        let functionLevels = renderer.functionLevels()
        func statePredicate(_ expression: CompiledExpression, negated: Bool = false) throws -> TLAExpressionSource {
            let rendered = try renderer.invariantPredicate(expression)
            let predicate = negated ? rendered.parenthesized().prefixed(.not) : rendered
            // TLC folds constant operators before registering invariants. Keep their
            // truth values unchanged while making initial-state witnesses observable.
            // A resolved function's level follows SANY: an argument it ignores does not raise the call's level.
            let requirements = expression.stateRequirements(operators: renderer.operators)
            let readsState = renderer.functions.isEmpty ? !requirements.variables.isEmpty
                : renderer.readsState(expression, functionLevels: functionLevels)
            guard !readsState, !requirements.requiresCompleteState,
                  let variable = layout.variables.first else { return predicate }
            let state = try renderer.stateSource(.stateVariable(variable.id))
            return predicate.parenthesized().infix(.and, state.infix(.equal, state).parenthesized())
        }
        typealias Section = TLAModuleSource.Section
        let invariants = try behavior.invariants.map {
            ($0.id, try Section.definition($0.name, body: statePredicate($0.predicate.expression)))
        } + behavior.reachabilityProperties.map {
            ($0.id, try Section.definition($0.name, body: statePredicate($0.predicate.expression, negated: true)))
        }
        let temporalProperties = try behavior.temporalProperties.map {
            ($0.id, try Section.definition($0.name, body: renderer.temporalSource($0)))
        }
        let constraint = try behavior.constraint.map {
            try Section.definition("StateConstraint", body: renderer.stateSource($0.expression))
        }
        let actionConstraint = try behavior.actionConstraint.map {
            try Section.definition("ActionConstraint", body: renderer.stateSource($0.expression))
        }
        let emittedActionNamesByID = Dictionary(
            uniqueKeysWithValues: layout.actions.map { ($0.id, $0.renderedName) }
        )
        let emittedActionCalls = try directActionCalls(
            behavior.actions,
            emittedActionNames: emittedActionNamesByID
        )
        let emittedActionCallNames = Dictionary(
            uniqueKeysWithValues: emittedActionCalls.map { ($0.call, $0.renderedName) }
        )
        let callsByAction = Dictionary(grouping: emittedActionCalls, by: { $0.call.action })
        let directModuleActions: [DirectModuleAction] = try layout.actions.enumerated().map { index, declaration in
            let compiled = behavior.actions[index]
            guard let renderedName = emittedActionNamesByID[compiled.id] else {
                throw CompilationDiagnostic(
                    code: .compilationIdentityMismatch,
                    stage: .rendering,
                    path: "actions[\(compiled.id.ordinal)]",
                    expected: "a rendered action name",
                    actual: "the compiled action identity is outside the compiled layout",
                    nextSafeAction: "Compile the source model again."
                )
            }
            var renderer = renderer
            let guardDefinitions = try renderer.outlineGuards(for: compiled)
            let renderedBody = try renderer.actionSource(compiled.body)
            return DirectModuleAction(
                guardDefinitions: guardDefinitions,
                sourceName: declaration.declaration.name,
                renderedName: renderedName,
                renderedParameters: try compiled.bindings.map { try renderer.binderName($0.binder) },
                renderedBody: renderedBody,
                calls: try callsByAction[compiled.id, default: []].map { emitted in
                    RenderedAction(
                        sourceName: declaration.declaration.name,
                        emittedBaseName: declaration.renderedName,
                        arguments: try emitted.call.arguments.map { try $0.rendered(using: layout) },
                        renderedName: emitted.renderedName
                    )
                },
                symbolicInvocation: compiled.bindings.contains { $0.literalMembers == nil }
                    ? try renderer.actionReferenceSource(compiled.id) : nil
            )
        }
        let directOutput = try renderedDirectModuleSource(
            definitionsBeforeInstances: definitionsBeforeInstances,
            definitionsAfterInstances: definitionsAfterInstances,
            renderedInstances: instances,
            recursiveFunctions: recursiveFunctions,
            renderedInvariants: invariants.map(\.1),
            renderedTemporalProperties: temporalProperties.map(\.1),
            renderedConstraint: constraint,
            renderedActionConstraint: actionConstraint,
            renderedActions: directModuleActions,
            emittedActionCallNames: emittedActionCallNames,
            renderedRefinements: renderedRefinements,
            renderedFormalModuleReplacements: renderedFormalModuleReplacements,
            renderer: renderer,
            layout: layout,
            behavior: behavior,
            requiredStandardModules: requiredStandardModules,
            importedNames: importedNames,
            instancesAfterBehavior: instancesAfterBehavior
        )
        let renderedConfiguration = configuration.includingIntrinsicInvariant(directOutput.evaluationInvariant)
        return RenderedModule(
            moduleName: name, moduleNames: renderer.moduleNames,
            source: directOutput.source, constantValues: constants,
            localDefinitions: (renderer.foldRightDefinition().map { [$0] } ?? []) + renderer.outlineDefinitions
                + (renderer.shapeOperators?.definitions ?? []) + renderer.checkedCallDeclarations(),
            evaluationFailureDeclarations: directOutput.evaluationFailureDeclarations,
            initialEvaluationFailure: directOutput.initialFailureAggregate,
            initialEvaluationFailureRecord: directOutput.initialFailureRecord,
            configuration: renderedConfiguration,
            renderedActions: directModuleActions.filter { !$0.sourceName.isEmpty }.flatMap(\.calls),
            symbolicActions: behavior.actions.filter { $0.bindings.contains { $0.literalMembers == nil } }.map(\.id),
            definitions: definitions, instances: instances, refinements: renderedRefinements,
            properties: Dictionary(uniqueKeysWithValues: (invariants + temporalProperties).map { ($0.0, $0.1.text) }),
            constraint: constraint?.text, actionConstraint: actionConstraint?.text,
            ordinaryInitialPredicates: directOutput.ordinaryInitialPredicates,
            selectedInitialPredicates: directOutput.selectedInitialPredicates,
            specificationDefinitions: directOutput.specificationDefinitions,
            temporalObligations: Dictionary(uniqueKeysWithValues: try behavior.temporalProperties.compactMap { property in
                guard let obligations = try renderer.temporalObligations(property.expression) else { return nil }
                return (property.id, obligations)
            }),
            temporalBindingNames: renderer.bindings.binders,
            actionFailureOperators: directOutput.actionFailures, orderedActionFailures: directOutput.orderedActionFailures
        )
    }

    private func renderedDirectModuleSource(
        definitionsBeforeInstances: [TLAModuleSource.Section],
        definitionsAfterInstances: [String],
        renderedInstances: [TLAModuleSource.Section],
        recursiveFunctions: [String],
        renderedInvariants: [TLAModuleSource.Section],
        renderedTemporalProperties: [TLAModuleSource.Section],
        renderedConstraint: TLAModuleSource.Section?,
        renderedActionConstraint: TLAModuleSource.Section?,
        renderedActions: [DirectModuleAction],
        emittedActionCallNames: [CompiledActionCall: String],
        renderedRefinements: [String],
        renderedFormalModuleReplacements: [String],
        renderer: CompiledTLARenderer,
        layout: CompiledLayout,
        behavior: CompiledBehavior,
        requiredStandardModules: Set<StandardModule>,
        importedNames: [String],
        instancesAfterBehavior: Bool
    ) throws -> DirectModuleOutput {
        let varNames = layout.variables.map(\.formalName)
        let isLibraryModule = varNames.isEmpty && renderedActions.isEmpty
        var standardModules = extendsModules
        standardModules += [.finiteSets, .sequences]
        if renderer.configuredInt64 != nil { standardModules.append(.integers) }
        standardModules += requiredStandardModules.sorted { $0.rawValue < $1.rawValue }
        if !symmetrySets.isEmpty { standardModules.append(.tlc) }
        var modules: [String] = []
        for module in standardModules.map(\.rawValue) + importedNames where !modules.contains(module) {
            modules.append(module)
        }
        var symmetryDefinitions: [String] = []
        let formalVariableSymbols = formalParameters
            .filter { $0.kind == .variable }
            .map(\.name)
        let symmetryParameterNames = try Dictionary(uniqueKeysWithValues: layout.parameters.map {
            ($0.reference, try renderer.binderName($0.binder))
        })
        for symmetry in symmetrySets {
            guard let permutations = symmetry.domain.renderedPermutations(parameterNames: symmetryParameterNames) else {
                throw CompilationDiagnostic(code: .unknownReference, stage: .rendering,
                    path: "symmetrySets.\(symmetry.variableName)", expected: "a rendered model parameter",
                    actual: "a missing parameter", nextSafeAction: "Use a model-owned parameter.")
            }
            symmetryDefinitions.append("Symm\(symmetry.variableName) == \(permutations)")
        }
        let declarations = TLAModuleSource.Declarations(
            wire: try renderer.configuredInt64.map { .syntax(try $0.definitionSyntax()) },
            constants: constantNames(including: try layout.parameters.map { try renderer.binderName($0.binder) }),
            assumptions: constants.sorted(by: { $0.name < $1.name }).map {
                .init($0.name, RenderedSpecification.renamingModelValues($0.value, names: modelValueSymbols))
            },
            symmetry: symmetryDefinitions, variables: varNames + formalVariableSymbols)
        typealias Section = TLAModuleSource.Section
        let instances = renderedInstances + (definitionsAfterInstances + renderedRefinements).map(Section.rendered)
        var lines: [Section] = []
        func completedSource() -> TLAModuleSource {
            var completed: [Section] = []
            func group(_ elements: [String]) {
                guard !elements.isEmpty else { return }
                completed += elements.map(Section.rendered)
                completed.append(.trivia([]))
            }
            // Outlined definitions can contain a fold, so FoldRight comes first.
            if let foldRight = renderer.foldRightDefinition() { group([foldRight]) }
            group(renderer.stringOrderDefinitions())
            group(renderer.outlineDefinitions + (renderer.shapeOperators?.definitions ?? [])
                + renderer.checkedCallDeclarations())
            for replacement in renderedFormalModuleReplacements { group([replacement]) }
            for definition in definitionsBeforeInstances { completed += [definition, .trivia([])] }
            group(recursiveFunctions)
            if !instancesAfterBehavior {
                for instance in instances { completed += [instance, .trivia([])] }
            }
            completed += lines
            if instancesAfterBehavior && !isLibraryModule {
                for instance in instances { completed += [instance, .trivia([])] }
            }
            return TLAModuleSource(name: name,
                headerComments: renderer.configuredInt64 == nil ? [] : [ConfiguredInt64.declaration],
                extends: modules, declarations: declarations, body: completed)
        }

        lines += try renderer.assumptions(behavior).map(Section.rendered)
        if behavior.assume != nil { lines.append(.trivia([])) }

        var occupied = renderer.reservedNames.union(renderer.bindings.binders.values)
            .union(renderer.bindings.operatorNames.values)
            .union(layout.declarations.map(\.name)).union(layout.properties.map(\.formalName))
            .union(layout.variables.map(\.formalName))
            .union(layout.actions.map(\.renderedName))
            .union(renderedActions.flatMap(\.calls).map(\.renderedName))
        if !isLibraryModule, varNames.count > 1, !occupied.contains("vars") {
            lines.append(try .definition("vars", body: .tuple(varNames.map(TLAExpressionSource.reference))))
            lines.append(.trivia([]))
            occupied.insert("vars")
        }
        var evaluationFailureDeclarations: [String] = []
        var actionFailures: [String: String] = [:]
        var orderedActionFailures: [String: [RenderedActionFailureSite]] = [:]
        var actionFailureReferences: [String] = []
        for index in behavior.enabledActionIndices {
            let renderedAction = renderedActions[index]
            guard !renderedAction.sourceName.isEmpty else { continue }
            let detailedFailureStart = evaluationFailureDeclarations.count
            let parameters = renderedAction.renderedParameters.joined(separator: ", ")
            let emittedName = renderedAction.renderedName
            lines += renderedAction.guardDefinitions.map(Section.rendered)
            lines.append(try .definition(emittedName, parameters: renderedAction.renderedParameters, body: renderedAction.renderedBody))
            let choiceFailure = try renderer.choiceFailure(behavior.actions[index].body)
            if let failure = choiceFailure {
                var failureName = "__SwiftTLAChoiceFailure\(index)"
                while occupied.contains(failureName) { failureName += "_" }
                let failureHeader = parameters.isEmpty ? failureName : "\(failureName)(\(parameters))"
                let declaration = "\(failureHeader) == \(failure)"
                lines.append(.rendered(declaration))
                evaluationFailureDeclarations.append(declaration)
                occupied.insert(failureName)
            }
            var overflowOccurrence = 0
            var divisionByZeroOccurrence = 0
            var negativeModuloOccurrence = 0
            var functionDomainOccurrence = 0
            var sequenceIndexOccurrence = 0
            var emptySequenceOccurrence = 0
            var noMatchingCaseOccurrence = 0
            var nextGuard = 0
            let scope = CandidateFailureScope(action: behavior.actions[index]) { bindings, predicate in
                var name = "__SwiftTLACandidateFails\(index)_\(nextGuard)"
                nextGuard += 1
                while !occupied.insert(name).inserted { name += "_" }
                var seen: Set<String> = []
                let parameters = try bindings.map(renderer.binderName).filter { seen.insert($0).inserted }
                let call = "\(name)(\(parameters.joined(separator: ", ")))"
                let declaration = "LOCAL \(call) == \(predicate)"
                evaluationFailureDeclarations.append(declaration)
                lines.append(.rendered(declaration))
                return call
            }
            let failures = try renderer.evaluationFailures(behavior.actions[index].body,
                retainingRHSBindings: orderedIntActionNames.contains(renderedAction.sourceName)
                    || (behavior.actions[index].bindings.isEmpty
                        && renderer.enums.integerAssignmentBinders(in: behavior.actions[index].body, requiresProjection: false) != nil),
                sharing: scope)
            var orderedSites: [RenderedActionFailureSite] = []
            for failure in failures {
                let occurrence: Int
                let failurePrefix: String
                let operandsPrefix: String?
                let operation: String?
                switch failure.kind {
                case .noMatchingCase:
                    occurrence = noMatchingCaseOccurrence
                    noMatchingCaseOccurrence += 1
                    failurePrefix = "__SwiftTLANoMatchingCaseFailure"
                    operandsPrefix = nil
                    operation = nil
                case .overflow(let name):
                    occurrence = overflowOccurrence
                    overflowOccurrence += 1
                    failurePrefix = "__SwiftTLAOverflowFailure"
                    operandsPrefix = "__SwiftTLAOverflowOperands"
                    operation = name.rawValue
                case .divisionByZero:
                    occurrence = divisionByZeroOccurrence
                    divisionByZeroOccurrence += 1
                    failurePrefix = "__SwiftTLADivisionByZeroFailure"
                    operandsPrefix = "__SwiftTLADivisionByZeroDivisor"
                    operation = nil
                case .negativeModuloDivisor:
                    occurrence = negativeModuloOccurrence
                    negativeModuloOccurrence += 1
                    failurePrefix = "__SwiftTLANegativeModuloDivisorFailure"
                    operandsPrefix = "__SwiftTLANegativeModuloDivisorValue"
                    operation = nil
                case .functionArgumentOutsideDomain:
                    occurrence = functionDomainOccurrence
                    functionDomainOccurrence += 1
                    failurePrefix = "__SwiftTLAFunctionArgumentOutsideDomainFailure"
                    operandsPrefix = nil
                    operation = nil
                case .sequenceIndexOutOfBounds:
                    occurrence = sequenceIndexOccurrence
                    sequenceIndexOccurrence += 1
                    failurePrefix = "__SwiftTLASequenceIndexOutOfBoundsFailure"
                    operandsPrefix = "__SwiftTLASequenceIndexOutOfBoundsOperands"
                    operation = nil
                case .emptySequence:
                    occurrence = emptySequenceOccurrence
                    emptySequenceOccurrence += 1
                    failurePrefix = "__SwiftTLAEmptySequenceFailure"
                    operandsPrefix = nil
                    operation = nil
                }
                let suffix = occurrence == 0 ? "\(index)" : "\(index)_\(occurrence)"
                var failureName = "\(failurePrefix)\(suffix)"
                while occupied.contains(failureName) { failureName += "_" }
                let failureHeader = parameters.isEmpty ? failureName : "\(failureName)(\(parameters))"
                let failureDeclaration = "\(failureHeader) == \(failure.predicate)"
                lines.append(.rendered(failureDeclaration))
                evaluationFailureDeclarations.append(failureDeclaration)
                occupied.insert(failureName)
                var retainedOperandsName: String?
                if let operandsPrefix {
                    guard let operands = failure.operands else {
                        throw CompiledValueType.diagnostic("rendering.evaluationFailure", "missing failure operands")
                    }
                    var operandsName = "\(operandsPrefix)\(suffix)"
                    while occupied.contains(operandsName) { operandsName += "_" }
                    let operandsHeader = parameters.isEmpty ? operandsName : "\(operandsName)(\(parameters))"
                    let operandsDeclaration = "\(operandsHeader) == \(operands)"
                    lines.append(.rendered(operandsDeclaration))
                    evaluationFailureDeclarations.append(operandsDeclaration)
                    occupied.insert(operandsName)
                    retainedOperandsName = operandsName
                }
                orderedSites.append(.init(predicate: failureName, operation: operation, operands: retainedOperandsName))
                if let operation {
                    var operationName = "__SwiftTLAOverflowOperation\(suffix)"
                    while occupied.contains(operationName) { operationName += "_" }
                    let operationHeader = parameters.isEmpty ? operationName : "\(operationName)(\(parameters))"
                    let declaration = "\(operationHeader) == \"\(operation)\""
                    lines.append(.rendered(declaration))
                    evaluationFailureDeclarations.append(declaration)
                    occupied.insert(operationName)
                }
                if let prefix = failure.rhsBindingsBefore {
                    var beforeName = "__SwiftTLAOverflowBefore\(suffix)"
                    while occupied.contains(beforeName) { beforeName += "_" }
                    let beforeHeader = parameters.isEmpty ? beforeName : "\(beforeName)(\(parameters))"
                    let before = renderRHSBindingPrefix(prefix)
                    let declaration = "\(beforeHeader) == (IF \(failureHeader) THEN \(before) ELSE <<>>)"
                    lines.append(.rendered(declaration))
                    evaluationFailureDeclarations.append(declaration)
                    occupied.insert(beforeName)
                }
            }
            if behavior.actions[index].bindings.isEmpty,
               let history = renderer.fullAlternativeFailureHistory(
                   behavior.actions[index].body, ordinal: behavior.actions[index].id.ordinal) {
                var historyName = "__SwiftTLAActionFailureHistory\(index)"
                while occupied.contains(historyName) { historyName += "_" }
                let historyHeader = parameters.isEmpty ? historyName : "\(historyName)(\(parameters))"
                lines.append(.rendered("\(historyHeader) == \(history)"))
                occupied.insert(historyName)
            }
            // Preserve callback precedence without imposing a traversal order on independent alternatives.
            if behavior.actions[index].body.emitsAtMostOneCandidate,
               orderedSites.contains(where: { $0.operation != nil }),
               try choiceFailure == nil || renderer.choiceIsOrderedByCheckedCall(behavior.actions[index].body) {
                orderedActionFailures[emittedName] = orderedSites
            }
            for call in renderedAction.calls where call.arguments.isEmpty == false {
                lines.append(.rendered("\(call.renderedName) == \(formalActionCall(named: emittedName, arguments: call.arguments))"))
            }
            let aggregate = try renderer.anyFailurePredicate(behavior.actions[index].body, sharing: scope)
            guard aggregate != nil || evaluationFailureDeclarations.count == detailedFailureStart else {
                throw CompiledValueType.diagnostic("rendering.anyEvaluationFailure",
                    "an action failure has no aggregate predicate")
            }
            // An empty row records a checked frame. An absent row means the exporter has no such evidence.
            if aggregate == nil, behavior.actions[index].body.hasOnlyTotalFrameOperations() {
                orderedActionFailures[emittedName] = []
            }
            if let aggregate {
                var name = "__SwiftTLAAnyEvaluationFailure\(index)"
                while occupied.contains(name) { name += "_" }
                let header = parameters.isEmpty ? name : "\(name)(\(parameters))"
                let declaration = "\(header) == \(aggregate)"
                lines.append(.rendered(declaration))
                evaluationFailureDeclarations.append(declaration)
                actionFailures[emittedName] = name
                actionFailureReferences.append(try renderer.actionReference(behavior.actions[index].id, named: name))
                occupied.insert(name)
            }
        }
        let evaluationInvariant: String?
        if actionFailureReferences.isEmpty {
            evaluationInvariant = nil
        } else {
            var name = "__SwiftTLAEvaluationOK"
            while occupied.contains(name) { name += "_" }
            let declaration = "\(name) == " + actionFailureReferences.map { "~(\($0))" }.joined(separator: " /\\ ")
            lines.append(.rendered(declaration))
            evaluationFailureDeclarations.append(declaration)
            evaluationInvariant = name
        }
        lines.append(.trivia([]))

        lines.append(contentsOf: renderedInvariants)
        if !renderedInvariants.isEmpty { lines.append(.trivia([])) }
        if let renderedConstraint {
            lines.append(renderedConstraint)
            lines.append(.trivia([]))
        }
        if let renderedActionConstraint {
            lines.append(renderedActionConstraint)
            lines.append(.trivia([]))
        }
        guard !isLibraryModule else {
            return DirectModuleOutput(source: completedSource(), evaluationFailureDeclarations: evaluationFailureDeclarations,
                evaluationInvariant: evaluationInvariant, initialFailureAggregate: nil, initialFailureRecord: nil,
                actionFailures: actionFailures, orderedActionFailures: orderedActionFailures)
        }

        let initializations = Dictionary(
            uniqueKeysWithValues: behavior.initializations.map {
                ($0.variable, $0.initialization)
            }
        )
        let intStateVariables = Set(layout.variables.filter {
            $0.resolvedValueType.map { $0 == .int } ?? ($0.generatedSwiftType == "Int")
        }.map(\.id))
        // Keep exact Swift bounds lazy for TLC's Int32-valued states.
        func intStatePredicate(_ name: String) -> String {
            if let integers = renderer.configuredInt64 { return "\(integers.inRange)(\(name))" }
            let small = "(\(name) >= \(TLAValue.int(Int(Int32.min)).description) /\\ \(name) <= \(TLAValue.int(Int(Int32.max)).description))"
            let allowed = "\(name) \\in \(TLAValue.int(Int.min).description)..\(TLAValue.int(Int.max).description)"
            return "(IF \(small) THEN TRUE ELSE \(allowed))"
        }
        var initialPredicates = try layout.variables.map { variable -> TLAExpressionSource in
            let name = variable.formalName
            guard let initialization = initializations[variable.id] else {
                throw CompilationDiagnostic(
                    code: .compilationIdentityMismatch,
                    stage: .rendering,
                    path: "variables.\(name).initialization",
                    expected: "a compiled initializer for this declared variable",
                    actual: "the compiled layout has no matching initializer",
                    nextSafeAction: "Compile the source model again."
                )
            }
            switch initialization {
            case .value(let expression):
                let assignment = try TLAExpressionSource.reference(name).infix(.equal, renderer.stateSource(expression))
                return try renderer.evaluationDefined(expression)
                    .map { TLAExpressionSource.text($0).ifThen(assignment, otherwise: .literal(.bool(false))) } ?? assignment
            case .memberOf(let set):
                let literal = set.computation
                let defined = try renderer.evaluationDefined(set)
                func guarded(_ predicate: TLAExpressionSource) -> TLAExpressionSource {
                    defined.map { TLAExpressionSource.text($0).ifThen(predicate, otherwise: .literal(.bool(false))) } ?? predicate
                }
                if case .randomSubset = literal.operation {
                    let count = try renderer.state(literal.children[0])
                    let domain = try renderer.state(literal.children[1])
                    return guarded(.text("(\(count) > 0 /\\ \(name) \\in \(domain))"))
                }
                func isRecord(_ expression: CompiledExpression) -> Bool {
                    var value = expression
                    while case .convert = value.operation { value = value.children[0] }
                    switch value.operation {
                    case .recordLiteral, .value(.record): return true
                    default: return false
                    }
                }
                let unionMembers: Bool = if case .set(let element) = literal.resultType {
                    element.unionAlternatives != nil
                } else {
                    false
                }
                let alternatives: [String]? = switch literal.operation {
                case .value(.set(let values)) where values.contains(where: {
                    if case .record = $0 { return true }
                    return false
                }):
                    try values.map { try renderer.literal($0) }
                case .setLiteral where unionMembers || literal.children.contains(where: isRecord):
                    try literal.children.map { try renderer.state($0) }
                default: nil
                }
                if let alternatives {
                    let alternatives = alternatives.sorted().map { "\(name) = \($0)" }
                    return guarded(.text(alternatives.isEmpty ? "FALSE" : "(\(alternatives.joined(separator: " \\/ ")))"))
                }
                return try guarded(.reference(name).infix(.member, renderer.stateSource(set)))
            }
        }
        initialPredicates += layout.variables.filter { intStateVariables.contains($0.id) }
            .map { .text(intStatePredicate($0.formalName)) }
        let ordinaryInitialPredicates = behavior.initialInvariant == nil ? [] : initialPredicates
        var selectedInitialInvariant: CompiledStatePredicate?
        if let selected = behavior.initialInvariant {
            guard let invariant = behavior.invariants.first(where: { $0.id == selected }) else {
                throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                    path: "initialStates", expected: "the selected compiled invariant",
                    actual: "missing invariant", nextSafeAction: "Compile the model again from its current source.")
            }
            selectedInitialInvariant = invariant
            if let guard_ = try renderer.evaluationDefined(invariant.predicate.expression) {
                initialPredicates.append(.text(guard_).ifThen(.reference(invariant.name), otherwise: .literal(.bool(false))))
            } else {
                initialPredicates.append(.reference(invariant.name))
            }
        }
        lines.append(try RenderedSpecificationDefinition.initialization(predicates: initialPredicates))
        lines.append(.trivia([]))

        // shortcut: prefixes without a definedness rule still need outcome lowering.
        func isTotalInitialExpression(_ expression: CompiledExpression) -> Bool {
            switch expression.operation {
            case .value, .stateVariable, .controlLocation:
                return true
            case .integerSet, .stringSet, .typeParameterValues:
                return expression.children.isEmpty
            case .convert, .setLiteral, .integerRange, .equal, .ifThenElse:
                return expression.children.allSatisfy(isTotalInitialExpression)
            default:
                return false
            }
        }
        for (index, variable) in layout.variables.enumerated() {
            guard case .memberOf(let set) = initializations[variable.id],
                  case .randomSubset = set.computation.operation,
                  set.computation.children.count == 2,
                  isTotalInitialExpression(set.computation.children[0]),
                  layout.variables.prefix(index).allSatisfy({ prior in
                      guard let initialization = initializations[prior.id] else { return false }
                      switch initialization {
                      case .value(let expression), .memberOf(let expression):
                          return isTotalInitialExpression(expression)
                      }
                  }) else { continue }
            var name = "__SwiftTLAInitialRandomSubsetCountFailure\(index)"
            while occupied.contains(name) { name += "_" }
            occupied.insert(name)
            var failedCount = "__SwiftTLAInitialFailedCount\(index)"
            while occupied.contains(failedCount) { failedCount += "_" }
            occupied.insert(failedCount)
            var prefixNames: [VariableID: String] = [:]
            for prior in layout.variables.prefix(index) {
                var binder = "__SwiftTLAInitialValue\(prior.id.ordinal)"
                while occupied.contains(binder) { binder += "_" }
                occupied.insert(binder)
                prefixNames[prior.id] = binder
            }
            let count = try renderer.state(set.computation.children[0], stateNames: prefixNames)
            var relation = "(\(failedCount) < 0 /\\ \(failedCount) = \(count))"
            for prior in layout.variables.prefix(index).reversed() {
                let binder = prefixNames[prior.id]!
                if intStateVariables.contains(prior.id) {
                    relation = "(IF \(intStatePredicate(binder)) THEN \(relation) ELSE FALSE)"
                }
                switch initializations[prior.id]! {
                case .value(let expression):
                    relation = "(LET \(binder) == \(try renderer.state(expression, stateNames: prefixNames)) IN \(relation))"
                case .memberOf(let expression):
                    relation = "(\\E \(binder) \\in \(try renderer.state(expression, stateNames: prefixNames)): \(relation))"
                }
            }
            lines.append(.rendered("\(name)(\(failedCount)) == \(relation)"))
        }
        var initialFailurePredicates: [String] = []
        var initialFailureRecordExpressions: [String] = []
        var initialFailureEventExpressions: [String] = []
        let requiredInitialFailures = InitialIntFailureObservation.required(
            behavior, layout: layout)
        var initialFailureRecordEligible = selectedInitialInvariant == nil
        func appendInitialEvaluationFailures(
            _ expression: CompiledExpression,
            after prefix: ArraySlice<(variable: VariableID, initialization: CompiledVariableInitialization)>,
            namePrefix: String,
            site: (variable: VariableID, initialization: CompiledVariableInitialization)?
        ) throws {
            let siteOrdinal = site?.variable.ordinal
            let indexSuffix = siteOrdinal.map(String.init) ?? ""
            for prior in prefix {
                let expression: CompiledExpression = switch prior.initialization {
                case .value(let expression), .memberOf(let expression): expression
                }
                let defined = try renderer.evaluationDefined(expression)
                guard isTotalInitialExpression(expression) || defined != nil else { return }
            }
            let occupiedBeforePrefix = occupied
            var prefixNames: [VariableID: String] = [:]
            for prior in prefix {
                var binder = "__SwiftTLAInitialValue\(prior.variable.ordinal)"
                while occupied.contains(binder) { binder += "_" }
                occupied.insert(binder)
                prefixNames[prior.variable] = binder
            }
            var occurrences: [String: Int] = [:]
            let arguments = prefix.compactMap { prefixNames[$0.variable] }.joined(separator: ", ")
            let parameters = arguments.isEmpty ? "" : "(\(arguments))"
            var reachedPrefixes: [(call: String, declaration: String)] = []
            let failures = try renderer.expressionEvaluationFailures(expression, stateNames: prefixNames) { condition in
                var name = "__SwiftTLA\(namePrefix)Reached\(indexSuffix)_\(reachedPrefixes.count)"
                while occupied.contains(name) { name += "_" }
                occupied.insert(name)
                let call = name + parameters
                let definition = "\(call) == \(condition)"
                reachedPrefixes.append((call, definition))
                lines.append(.rendered(definition))
                return call
            }
            if failures.isEmpty {
                switch site?.initialization {
                case .none, .some(.memberOf(_)): occupied = occupiedBeforePrefix
                case .some(.value(_)): break
                }
            }
            for failure in failures {
                let stem: String
                let operation: String?
                switch failure.kind {
                case .noMatchingCase:
                    stem = "NoMatchingCase"
                    operation = nil
                case .overflow(let kind):
                    stem = "Overflow"
                    operation = kind.rawValue
                case .divisionByZero:
                    stem = "DivisionByZero"
                    operation = nil
                case .negativeModuloDivisor:
                    stem = "NegativeModuloDivisor"
                    operation = nil
                case .functionArgumentOutsideDomain:
                    stem = "FunctionArgumentOutsideDomain"
                    operation = nil
                case .sequenceIndexOutOfBounds:
                    stem = "SequenceIndexOutOfBounds"
                    operation = nil
                case .emptySequence:
                    stem = "EmptySequence"
                    operation = nil
                }
                let occurrence = occurrences[stem, default: 0]
                occurrences[stem] = occurrence + 1
                let suffix = indexSuffix + (occurrence == 0 ? "" : "_\(occurrence)")
                var name = "__SwiftTLA\(namePrefix)\(stem)Failure\(suffix)"
                while occupied.contains(name) { name += "_" }
                occupied.insert(name)
                let operandsName: String?
                if failure.operands != nil {
                    var name = "__SwiftTLA\(namePrefix)FailedOperands\(suffix)"
                    while occupied.contains(name) { name += "_" }
                    occupied.insert(name)
                    operandsName = name
                } else {
                    operandsName = nil
                }
                var relation = failure.predicate
                var selection = failure.predicate
                var record: String?
                var events: String?
                if case .overflow(.addition) = failure.kind,
                   let siteOrdinal, let operands = failure.operands {
                    let before = layout.variables.filter { prefixNames[$0.id] != nil }
                        .sorted { FormalStringIdentity.less($0.formalName, $1.formalName) }
                        .map { variable in
                            "[name |-> \(TLAValue.string(variable.formalName)), value |-> \(prefixNames[variable.id]!)]"
                        }.joined(separator: ", ")
                    let event = "[site |-> \(siteOrdinal), kind |-> \"integerOverflow.addition\", operands |-> \(operands), before |-> <<\(before)>>]"
                    record = "(IF \(failure.predicate) THEN \(event) ELSE FALSE)"
                    if requiredInitialFailures.events {
                        events = "(IF \(failure.predicate) THEN {\(event)} ELSE {})"
                    }
                } else {
                    initialFailureRecordEligible = false
                }
                if let operandsName, let operands = failure.operands {
                    relation = "(IF \(failure.predicate) THEN \(operandsName) = \(operands) ELSE FALSE)"
                }
                for prior in prefix.reversed() {
                    let binder = prefixNames[prior.variable]!
                    if intStateVariables.contains(prior.variable) {
                        let predicate = intStatePredicate(binder)
                        relation = "(IF \(predicate) THEN \(relation) ELSE FALSE)"
                        selection = "(IF \(predicate) THEN \(selection) ELSE FALSE)"
                        record = record.map { "(IF \(predicate) THEN \($0) ELSE FALSE)" }
                        events = events.map { "(IF \(predicate) THEN \($0) ELSE {})" }
                    }
                    switch prior.initialization {
                    case .value(let expression):
                        let value = try renderer.state(expression, stateNames: prefixNames)
                        let bound = "(LET \(binder) == \(value) IN \(relation))"
                        let selected = "(LET \(binder) == \(value) IN \(selection))"
                        record = record.map { "(LET \(binder) == \(value) IN \($0))" }
                        events = events.map { "(LET \(binder) == \(value) IN \($0))" }
                        let defined = try renderer.evaluationDefined(expression, stateNames: prefixNames)
                        relation = defined
                            .map { "(IF \($0) THEN \(bound) ELSE FALSE)" } ?? bound
                        selection = defined
                            .map { "(IF \($0) THEN \(selected) ELSE FALSE)" } ?? selected
                        if let defined {
                            record = record.map { "(IF \(defined) THEN \($0) ELSE FALSE)" }
                            events = events.map { "(IF \(defined) THEN \($0) ELSE {})" }
                        }
                    case .memberOf(let expression):
                        initialFailureRecordEligible = false
                        record = nil
                        let domain = try renderer.state(expression, stateNames: prefixNames)
                        let bound = "(\\E \(binder) \\in \(domain): \(relation))"
                        let selected = "(\\E \(binder) \\in \(domain): \(selection))"
                        let defined = try renderer.evaluationDefined(expression, stateNames: prefixNames)
                        relation = defined
                            .map { "(IF \($0) THEN \(bound) ELSE FALSE)" } ?? bound
                        selection = defined
                            .map { "(IF \($0) THEN \(selected) ELSE FALSE)" } ?? selected
                        events = events.map { "UNION {\($0) : \(binder) \\in \(domain)}" }
                        if let defined { events = events.map { "(IF \(defined) THEN \($0) ELSE {})" } }
                    }
                }
                initialFailurePredicates.append(selection)
                if let record { initialFailureRecordExpressions.append(record) }
                if let events { initialFailureEventExpressions.append(events) }
                let parameters = operandsName.map { "(\($0))" } ?? ""
                let declaration = "\(name)\(parameters) == \(relation)"
                lines.append(.rendered(declaration))
                if let operation {
                    var operationName = "__SwiftTLA\(namePrefix)OverflowOperation\(suffix)"
                    while occupied.contains(operationName) { operationName += "_" }
                    occupied.insert(operationName)
                    lines.append(try .definition(operationName, body: .literal(.string(operation))))
                }
            }
        }
        for (index, initialization) in behavior.initializations.enumerated() {
            let expression: CompiledExpression = switch initialization.initialization {
            case .value(let value): value
            case .memberOf(let domain): domain
            }
            try appendInitialEvaluationFailures(expression,
                after: behavior.initializations.prefix(index), namePrefix: "Initial",
                site: initialization)
        }
        if let selectedInitialInvariant {
            try appendInitialEvaluationFailures(selectedInitialInvariant.predicate.expression,
                after: behavior.initializations[...], namePrefix: "SelectedInitial", site: nil)
        }
        let initialFailureAggregate: String?
        if initialFailurePredicates.isEmpty {
            initialFailureAggregate = nil
        } else {
            var name = "__SwiftTLAAnyInitialEvaluationFailure"
            while occupied.contains(name) { name += "_" }
            occupied.insert(name)
            lines.append(.rendered("\(name) == " + initialFailurePredicates.map { "(\($0))" }.joined(separator: " \\/ ")))
            initialFailureAggregate = name
        }
        let initialFailureRecord: String?
        let requiresInitialFailureRecord = initialFailureRecordEligible
            && !initialFailureRecordExpressions.isEmpty
            && initialFailureRecordExpressions.count == initialFailurePredicates.count
            && behavior.initializations.allSatisfy({ if case .value = $0.initialization { true } else { false } })
        if requiresInitialFailureRecord {
            var name = "__SwiftTLASelectedInitialFailureRecord"
            while occupied.contains(name) { name += "_" }
            occupied.insert(name)
            let selected = Array(zip(initialFailurePredicates, initialFailureRecordExpressions)).reversed()
                .reduce("FALSE") { rest, entry in
                    "(IF \(entry.0) THEN \(entry.1) ELSE \(rest))"
                }
            lines.append(.rendered("\(name) == \(selected)"))
            initialFailureRecord = name
        } else {
            initialFailureRecord = nil
        }
        if requiredInitialFailures.events {
            guard !initialFailureEventExpressions.isEmpty,
                  initialFailureEventExpressions.count == initialFailurePredicates.count else {
                throw CompilationDiagnostic(code: .compilationIdentityMismatch, stage: .rendering,
                    path: "tla.initialEvaluationFailureEvents",
                    expected: "one event set for every checked initial failure site",
                    actual: "an initial failure event set is missing",
                    nextSafeAction: "Regenerate the TLA+ initial failure event sets.")
            }
            var name = "__SwiftTLAInitialFailureEvents"
            while occupied.contains(name) { name += "_" }
            occupied.insert(name)
            lines.append(.rendered("\(name) == UNION {\(initialFailureEventExpressions.joined(separator: ", "))}"))
        }
        if lines.last != .trivia([]) { lines.append(.trivia([])) }

        let invocations = renderedActions
            .filter { $0.sourceName.isEmpty == false }
            .flatMap { $0.symbolicInvocation.map { [$0] } ?? $0.calls.map { .reference($0.renderedName) } }
        if let next = try Section.next(invocations: invocations) { lines.append(next) }
        lines.append(.trivia([]))

        let specifications = [(layout.specificationName, behavior.fairness)]
            + behavior.fairnessProfiles.map { ($0.operatorName, $0.fairness) }
        let specificationDefinitions = try specifications.map { name, fairness in
            let clauses = try fairness.map {
                try renderer.fairness($0, variables: varNames, actionCalls: emittedActionCallNames)
            }
            return RenderedSpecificationDefinition(name: name, frame: varNames, fairness: clauses)
        }
        for definition in specificationDefinitions {
            lines.append(try definition.source())
            lines.append(.trivia([]))
        }
        for view in behavior.validationViews {
            lines.append(try .definition("__SwiftTLAView\(view.index)", body: renderer.stateSource(view.expression)))
        }
        for scenario in behavior.validationScenarios {
            if let postcondition = scenario.postcondition {
                lines.append(try .definition(scenario.postconditionName!, body: renderer.stateSource(postcondition)))
            }
        }
        if !behavior.validationViews.isEmpty || behavior.validationScenarios.contains(where: { $0.postcondition != nil }) {
            lines.append(.trivia([]))
        }
        lines.append(contentsOf: renderedTemporalProperties)
        if !renderedTemporalProperties.isEmpty { lines.append(.trivia([])) }
        return DirectModuleOutput(source: completedSource(), evaluationFailureDeclarations: evaluationFailureDeclarations,
            evaluationInvariant: evaluationInvariant, initialFailureAggregate: initialFailureAggregate,
            initialFailureRecord: initialFailureRecord, actionFailures: actionFailures, orderedActionFailures: orderedActionFailures,
            ordinaryInitialPredicates: ordinaryInitialPredicates,
            selectedInitialPredicates: selectedInitialInvariant == nil ? nil : initialPredicates,
            specificationDefinitions: specificationDefinitions)
    }

    func tlcConfiguration(specificationName: String, behavior: CompiledBehavior, replacements: [TLCModuleReplacement],
        refinementNames: [String], hasState: Bool) -> TLCConfiguration {
        var lines: [TLCDeclaration] = constants.sorted(by: { $0.name < $1.name }).map {
            .constant($0.name, $0.value)
        }
        for replacement in replacements {
            lines.append(.replacement(replacement.operatorName, module: replacement.moduleName,
                target: replacement.definitionName))
        }
        for name in modelValueNames.subtracting(constants.map(\.name)).sorted() {
            lines.append(.constant(modelValueSymbols[name] ?? name, .constant(name)))
        }
        if behavior.constraint != nil { lines.append(.constraint("StateConstraint")) }
        if behavior.actionConstraint != nil { lines.append(.actionConstraint("ActionConstraint")) }
        let assumptionsOnly = !hasState && behavior.actions.isEmpty
            && behavior.invariants.isEmpty && behavior.reachabilityProperties.isEmpty
            && behavior.temporalProperties.isEmpty && refinementNames.isEmpty && behavior.assume != nil
            && behavior.constraint == nil && behavior.actionConstraint == nil && behavior.fairness.isEmpty
        return TLCConfiguration(
            specificationName: specificationName, assumptionsOnly: assumptionsOnly,
            declarations: lines,
            checkDeadlock: assumptionsOnly ? false : behavior.checkDeadlock,
            invariants: behavior.invariants.map(\.name),
            reachabilityProperties: behavior.reachabilityProperties.map(\.name),
            properties: behavior.temporalProperties.map(\.name),
            refinements: refinementNames,
            symmetry: symmetrySets.map { "Symm\($0.variableName)" },
            viewOperators: behavior.validationViews.map { "__SwiftTLAView\($0.index)" },
            postconditionOperators: behavior.validationScenarios.compactMap(\.postconditionName)
        )
    }

}
