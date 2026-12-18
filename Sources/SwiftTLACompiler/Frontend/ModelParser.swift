import SwiftTLACompilerSupport
import SwiftTLA
import SwiftTLAStandardLibraries
import SwiftSyntax
import SwiftBasicFormat
import Foundation

/// Where each declaration of one parsed model starts in its source, for placing a compiler diagnostic.
///
/// The parser returns these with the model. They never reach generated output.
package struct DeclarationLocations: Sendable {
    var state: [String: [Int]] = [:]
    var actions: [String: [Int]] = [:]
    var processDomains: [Int] = []
    var properties: [String: [Int]] = [:]
    var formalDependencies: [String: [Int]] = [:]
    var symmetries: [Int] = []

    /// The source offset of the one declaration a compiler diagnostic path names, if exactly one does.
    package func offset(for diagnosticPath: String) -> Int? {
        stateDeclarationOffset(for: diagnosticPath)
            ?? actionDeclarationOffset(for: diagnosticPath)
            ?? processDomainOffset(for: diagnosticPath)
            ?? propertyDeclarationOffset(for: diagnosticPath)
            ?? formalDependencyOffset(for: diagnosticPath)
            ?? symmetryDeclarationOffset(for: diagnosticPath)
    }

    func stateDeclarationOffset(for diagnosticPath: String) -> Int? {
        let prefix = diagnosticPath.hasPrefix("nativeMachine.variables.")
            ? "nativeMachine.variables." : "variables."
        guard diagnosticPath.hasPrefix(prefix) else { return nil }
        let suffix = diagnosticPath.dropFirst(prefix.count)
        let name = String(suffix.prefix { $0 != "." && $0 != " " && $0 != "→" })
        guard let offsets = state[name], offsets.count == 1 else { return nil }
        return offsets[0]
    }

    func actionDeclarationOffset(for diagnosticPath: String) -> Int? {
        let prefix = diagnosticPath.hasPrefix("nativeMachine.actions.")
            ? "nativeMachine.actions." : "actions."
        guard diagnosticPath.hasPrefix(prefix) else { return nil }
        let suffix = diagnosticPath.dropFirst(prefix.count)
        let end = suffix.range(of: " → ")?.lowerBound ?? suffix.endIndex
        let name = String(suffix[..<end])
        guard let offsets = actions[name], offsets.count == 1 else { return nil }
        return offsets[0]
    }

    func processDomainOffset(for diagnosticPath: String) -> Int? {
        let prefix = "authoredPlusCal.processes["
        guard diagnosticPath.hasPrefix(prefix),
              let close = diagnosticPath.firstIndex(of: "]"),
              let index = Int(diagnosticPath[diagnosticPath.index(diagnosticPath.startIndex,
                  offsetBy: prefix.count)..<close]),
              diagnosticPath[diagnosticPath.index(after: close)...].hasPrefix(".domain"),
              processDomains.indices.contains(index) else { return nil }
        return processDomains[index]
    }

    func propertyDeclarationOffset(for diagnosticPath: String) -> Int? {
        let path = diagnosticPath.hasPrefix("nativeMachine.")
            ? diagnosticPath.dropFirst("nativeMachine.".count) : diagnosticPath[...]
        let end = path.range(of: " → ")?.lowerBound ?? path.endIndex
        var key = String(path[..<end])
        guard key.hasPrefix("invariants.") || key.hasPrefix("reachabilityProperties.")
            || key.hasPrefix("temporalProperties.") || key.hasPrefix("refinements.")
            || key.hasPrefix("generatedModelInstances.") || key.hasPrefix("generatedRefinements.")
            || key.hasPrefix("validation.") || key.hasPrefix("fairnessProfiles.") else { return nil }
        while true {
            if let offsets = properties[key] {
                return offsets.count == 1 ? offsets[0] : nil
            }
            guard key.hasPrefix("refinements.") || key.hasPrefix("generatedRefinements."),
                  let dot = key.lastIndex(of: ".") else { return nil }
            key = String(key[..<dot])
        }
    }

    func formalDependencyOffset(for diagnosticPath: String) -> Int? {
        guard let offsets = formalDependencies[diagnosticPath], offsets.count == 1 else { return nil }
        return offsets[0]
    }

    func symmetryDeclarationOffset(for diagnosticPath: String) -> Int? {
        guard diagnosticPath.hasPrefix("symmetrySets["),
              let close = diagnosticPath.firstIndex(of: "]"),
              let index = Int(diagnosticPath[diagnosticPath.index(diagnosticPath.startIndex, offsetBy: "symmetrySets[".count)..<close]),
              symmetries.indices.contains(index) else { return nil }
        return symmetries[index]
    }
}

/// Shared syntax decoder for a model and its formal declarations.
///
/// A session is created inside `ModelParser.parse(_:)` (or for one expression in a parser test) with every input
/// in its initializer; the inputs are constants. The remaining stored properties are the walk's own lexical
/// state and what it has read so far, which `parse(_:)` returns as a `ParsedSource` value.
package final class ParserSession {
    let armLocation: ((Syntax, Syntax) -> String?)?
    let invariantLocation: ((Syntax) -> String?)?
    let effectBinding: String?
    let sourceModelTypeName: String?
    let structActions: [StructModelSyntax.ActionMethod]
    private let primitiveBindings: ModelPrimitiveBindings
    var enablednessDiagnostic: SourceParseDiagnostic?
    var symmetryDeclarations: [SymmetrySetDecl] = []
    var authoredActionNames: [String: String] = [:]
    /// For each process turn that takes values earlier turns returned, by Swift name: where each parameter's value waits.
    var processHandedValues: [String: [GeneratedSurface.HandedValue?]] = [:]
    /// What each step inside a procedure passes to its method, by the formal name of its action.
    var procedureStepArguments: [String: [StateExpr]] = [:]
    /// Where the calls of the process stand at each turn inside a procedure.
    var processProcedureCalls: GeneratedSurface.ProcedureCalls?
    var declarationLocations = DeclarationLocations()
    /// The source location of each choice arm, keyed by the arm's ordinal among the model's arms.
    var branchLocations: [Int: String] = [:]
    var invariantLocations: [String: String] = [:]
    private var armKeys: [[Int]: Int] = [:]

    /// The key of a choice arm in the generated machine's location table: its ordinal among the model's arms in
    /// the order the parser meets them, which depends on the model's structure only. Its location stays a source location.
    func locateArm(_ arm: FunctionCallExprSyntax) -> Int? {
        guard let end = arm.rightParen else { return nil }
        return locateArm(arm, from: arm.calledExpression, through: end)
    }

    func locateArm(_ arm: some SyntaxProtocol, from start: some SyntaxProtocol, through end: some SyntaxProtocol) -> Int? {
        guard let armLocation, let location = armLocation(Syntax(start), Syntax(end)) else { return nil }
        let path = structuralPath(of: arm)
        let key = armKeys[path] ?? armKeys.count
        armKeys[path] = key
        branchLocations[key] = location
        return key
    }

    func recordStateDeclaration(named name: String, at binding: PatternBindingSyntax) {
        declarationLocations.state[name, default: []].append(
            binding.pattern.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    func recordActionDeclaration(label: String, procedure: String? = nil, at call: FunctionCallExprSyntax) {
        let prefix = procedure.map { "procedure.\($0)." } ?? ""
        let name = prefix + label
        if let member = call.arguments.first?.expression.as(MemberAccessExprSyntax.self) {
            authoredActionNames[name] = prefix + member.declName.baseName.sourceIdentifierName
        }
        declarationLocations.actions[name, default: []].append(
            call.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    func recordPropertyDeclaration(named name: String, reachability: Bool, at call: FunctionCallExprSyntax) {
        let kind = reachability ? "reachabilityProperties" : "invariants"
        declarationLocations.properties["\(kind).\(name)", default: []].append(
            call.positionAfterSkippingLeadingTrivia.utf8Offset)
        if !reachability, let location = invariantLocation?(Syntax(call)) {
            invariantLocations[name] = location
        }
    }

    func recordTemporalDeclaration(named name: String, at call: FunctionCallExprSyntax) {
        declarationLocations.properties["temporalProperties.\(name)", default: []].append(
            call.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    func recordRefinementDeclaration(named name: String, at call: FunctionCallExprSyntax) {
        declarationLocations.properties["refinements.\(name)", default: []].append(
            call.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    func recordRefinementMapping(named name: String, target: String, at expression: ExprSyntax) {
        declarationLocations.properties["refinements.\(name).mappings.\(target)", default: []].append(
            expression.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    func recordFormalDependency(named definition: String, target: String, at expression: ExprSyntax) {
        declarationLocations.formalDependencies["definitions.\(definition).dependencies.\(target)", default: []].append(
            expression.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    func recordValidationBinding(named scenario: String, parameter: String, at value: ExprSyntax) {
        declarationLocations.properties["validation.\(scenario).\(parameter)", default: []].append(
            value.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    func recordValidationSymmetry(named scenario: String, at value: ExprSyntax) {
        declarationLocations.properties["validation.\(scenario).symmetry", default: []].append(
            value.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    func recordValidationFairness(named scenario: String, at value: ExprSyntax) {
        declarationLocations.properties["validation.\(scenario).fairness", default: []].append(
            value.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    /// The lexical bindings visible while decoding one typed facade expression.
    package struct TypedFacadeScope: Sendable {
        private enum Meaning: Sendable {
            case value(StateExpr)
            case recursiveOperator(String)
            /// A closure parameter of a helper function: an operator parameter of its definition.
            case operatorParameter(String, arity: Int)
            case checkingScope
            case checkingSummary
        }

        private struct Binding: Sendable {
            let sourceName: String?
            let meaning: Meaning
            let shape: CompiledValueType?
            var declaredField: String? = nil
            var dependsOnChoice = false
        }

        package static let empty = Self(bindings: [])

        private let bindings: [Binding]

        var isEmpty: Bool { bindings.isEmpty }

        func containsBinding(named name: String?) -> Bool {
            guard let name else { return false }
            return bindings.contains { $0.sourceName?.utf8.elementsEqual(name.utf8) == true }
        }

        func merging(_ local: Self) -> Self {
            Self(bindings: bindings.filter { !local.containsBinding(named: $0.sourceName) } + local.bindings)
        }

        private init(bindings: [Binding]) {
            self.bindings = bindings
        }

        func extendingCheckingScope(_ name: String) -> Self {
            Self(bindings: bindings + [.init(sourceName: name, meaning: .checkingScope, shape: nil)])
        }

        func extendingCheckingSummary(_ name: String) -> Self {
            Self(bindings: bindings + [.init(sourceName: name, meaning: .checkingSummary, shape: nil)])
        }

        func isCheckingSummary(_ reference: DeclReferenceExprSyntax) -> Bool {
            guard let binding = bindings.last(where: { $0.sourceName?.utf8.elementsEqual(reference.baseName.sourceIdentifierName.utf8) == true }),
                  case .checkingSummary = binding.meaning else { return false }
            return true
        }

        func isCheckingScope(_ reference: DeclReferenceExprSyntax) -> Bool {
            guard let binding = bindings.last(where: { $0.sourceName?.utf8.elementsEqual(reference.baseName.sourceIdentifierName.utf8) == true }),
                  case .checkingScope = binding.meaning else { return false }
            return true
        }

        func value(for reference: DeclReferenceExprSyntax) -> StateExpr? {
            guard let binding = bindings.last(where: { $0.sourceName?.utf8.elementsEqual(reference.baseName.sourceIdentifierName.utf8) == true }),
                  case .value(let value) = binding.meaning
            else { return nil }
            return value
        }

        func declaringField(_ name: String?, root: String, shape: CompiledValueType?) -> Self {
            Self(bindings: bindings + [Binding(sourceName: name, meaning: .value(.variable(root)), shape: shape, declaredField: root)])
        }

        func hasField(_ name: String, ofType type: CompiledValueType? = nil) -> Bool {
            bindings.contains {
                $0.declaredField?.utf8.elementsEqual(name.utf8) == true && (type == nil || type == $0.shape)
            }
        }

        func binderName(for source: String, in context: some SyntaxProtocol, ordinal: Int = 0) -> String {
            if source != "_", !source.hasPrefix("$"), !containsBinding(named: source), !hasField(source) {
                return source
            }
            let proposed = structuralBinderName(.expression, of: context, ordinal: ordinal)
            var occupied = Set(bindings.compactMap(\.sourceName))
            occupied.formUnion(bindings.compactMap(\.declaredField))
            for binding in bindings {
                if case .value(.variable(let name)) = binding.meaning { occupied.insert(name) }
            }
            return StateExpr.freshBoundName(proposed, avoiding: occupied)
        }

        func recursiveOperator(for reference: DeclReferenceExprSyntax) -> String? {
            guard let binding = bindings.last(where: { $0.sourceName?.utf8.elementsEqual(reference.baseName.sourceIdentifierName.utf8) == true }),
                  case .recursiveOperator(let name) = binding.meaning
            else { return nil }
            return name
        }

        func operatorParameter(for reference: DeclReferenceExprSyntax) -> (name: String, arity: Int)? {
            guard let binding = bindings.last(where: { $0.sourceName?.utf8.elementsEqual(reference.baseName.sourceIdentifierName.utf8) == true }),
                  case .operatorParameter(let name, let arity) = binding.meaning
            else { return nil }
            return (name, arity)
        }

        func extending(operatorParameter sourceName: String, arity: Int) -> Self {
            Self(bindings: bindings + [Binding(sourceName: sourceName, meaning: .operatorParameter(sourceName, arity: arity), shape: nil)])
        }

        func declaredField(for reference: DeclReferenceExprSyntax) -> String? {
            bindings.last(where: { $0.sourceName?.utf8.elementsEqual(reference.baseName.sourceIdentifierName.utf8) == true })?.declaredField
        }

        func shape(for reference: DeclReferenceExprSyntax) -> CompiledValueType? {
            bindings.last(where: { $0.sourceName?.utf8.elementsEqual(reference.baseName.sourceIdentifierName.utf8) == true })?.shape
        }

        func extending(
            bindings: [(sourceName: String, value: StateExpr)]
        ) -> Self {
            Self(bindings: self.bindings + bindings.map {
                Binding(sourceName: $0.sourceName, meaning: .value($0.value), shape: nil)
            })
        }

        func extending(
            binding sourceName: String,
            to value: StateExpr,
            shape: CompiledValueType? = nil,
            dependsOnChoice: Bool = false
        ) -> Self {
            Self(bindings: bindings + [Binding(sourceName: sourceName, meaning: .value(value), shape: shape,
                dependsOnChoice: dependsOnChoice)])
        }

        func dependsOnChoice(_ expression: StateExpr) -> Bool {
            guard bindings.contains(where: \.dependsOnChoice) else { return false }
            let names = expression.freeVariableNames
            return bindings.contains { binding in
                guard binding.dependsOnChoice, case .value(.variable(let name)) = binding.meaning else { return false }
                return names.contains(name)
            }
        }

        func extending(
            recursiveOperator sourceName: String,
            named name: String,
            resultShape: CompiledValueType?
        ) -> Self {
            Self(bindings: bindings + [Binding(
                sourceName: sourceName,
                meaning: .recursiveOperator(name),
                shape: resultShape
            )])
        }

    }

    /// Facts scoped to one syntax tree and macro expansion.
    var constants: [ConstantDecl] = []
    let sourceTypes: SourceTypeMetadata
    let sourceTypeResolver: SourceTypeResolver

    func nominalStructType(_ expression: ExprSyntax) -> CompiledValueType? {
        var expression = expression
        if let member = expression.as(MemberAccessExprSyntax.self),
           member.declName.baseName.sourceIdentifierName == "expression", let base = member.base {
            expression = base
        }
        guard let path = Self.sourceTypePath(expression), let name = path.last,
              sourceTypes.structs[name] != nil || sourceTypes.aliases[name] != nil ||
              sourceTypes.structs[path.joined(separator: ".")] != nil ||
              (path.first == sourceModelTypeName && sourceTypes.structs[path.dropFirst().joined(separator: ".")] != nil),
              let type = try? sourceTypeResolver.resolve(expression.trimmedDescription),
              type.recordFields != nil else { return nil }
        return type
    }

    private func decodeNominalRecord(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        guard let type = nominalStructType(call.calledExpression),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
        if let reference = call.calledExpression.as(DeclReferenceExprSyntax.self), scope.value(for: reference) != nil { return nil }
        guard let declared = type.recordFields else { return nil }
        var fields: [StateRecordExpression.Field] = []
        for argument in call.arguments {
            guard let name = argument.label?.sourceIdentifierName,
                  let value = decodeTypedFacadeValue(argument.expression, scope: scope,
                    expectedType: declared.first { $0.name == name }?.type) else { return nil }
            fields.append(.init(name: name, value: value))
        }
        return .recordLiteral(.init(orderedFields: fields, nativeType: type))
    }

    /// The memberwise constructor of a generic helper record can reach the formal IR before its fields are specialized.
    private func decodeGenericHelperRecord(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        guard decodesHelperBody, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let reference = call.calledExpression.as(DeclReferenceExprSyntax.self),
              !scope.containsBinding(named: reference.baseName.sourceIdentifierName),
              let record = sourceTypes.structs[reference.baseName.sourceIdentifierName], record.genericParameterClause != nil,
              record.attributes.contains(where: {
                  $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "_TLARecordValue"
              }),
              !record.memberBlock.members.contains(where: { $0.decl.is(InitializerDeclSyntax.self) }) else { return nil }
        let stored = record.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
            .filter { !$0.modifiers.contains { ["static", "class"].contains($0.name.text) } }
        guard stored.allSatisfy({ $0.attributes.isEmpty }) else { return nil }
        let fields = stored.flatMap(\.bindings)
        let names = fields.compactMap { field -> String? in
            guard field.initializer == nil, field.accessorBlock == nil,
                  let binding = field.pattern.as(IdentifierPatternSyntax.self) else { return nil }
            return binding.identifier.sourceIdentifierName
        }
        guard names.count == fields.count, names.count == call.arguments.count else { return nil }
        var values: [StateRecordExpression.Field] = []
        for (name, argument) in zip(names, call.arguments) {
            guard argument.label?.sourceIdentifierName == name,
                  let value = decodeTypedFacadeValue(argument.expression, scope: scope) else { return nil }
            values.append(.init(name: name, value: value))
        }
        return .recordLiteral(.init(values))
    }

    private func projectImportedRecord(_ value: StateExpr, call: FunctionCallExprSyntax) -> StateExpr? {
        guard let witness = call.arguments.first(where: { $0.label?.text == "as" })?.expression
            .as(MemberAccessExprSyntax.self), witness.declName.baseName.sourceIdentifierName == "self",
              let source = witness.base, let type = nominalStructType(source) else {
            return value
        }
        return projectImportedRecord(value, as: type, typeSpelling: source.trimmedDescription)
    }

    func projectImportedRecord(_ value: StateExpr, as type: CompiledValueType, typeSpelling: String) -> StateExpr? {
        guard let fields = type.recordFields else { return value }
        guard let shape = try? sourceTypeResolver.formalShape(for: typeSpelling), shape.isSupported else {
            algorithmParseFailure = "Imported record '\(type.swiftType)' requires supported field types for its checked projection."
            return nil
        }
        let name = StateExpr.freshBoundName("__importedRecord", avoiding: value.freeVariableNames)
        return .letValue(name, .assertView(value, shape), .recordLiteral(.init(
            orderedFields: fields.map { .init(name: $0.name, value: .recordAccess(.variable(name), $0.name)) },
            nativeType: type)))
    }

    /// Source bindings visible to the source expression currently being parsed.
    let configurationReceiver: String?
    let configurationFields: [AuthoredStateField]
    var configurationParameters: [String: (reference: ParameterReference, type: CompiledValueType)] = [:]

    func configurationParameter(_ expression: ExprSyntax, in scope: TypedFacadeScope) -> (reference: ParameterReference, type: CompiledValueType)? {
        guard let member = expression.as(MemberAccessExprSyntax.self),
              let receiver = member.base?.as(DeclReferenceExprSyntax.self),
              receiver.baseName.text == configurationReceiver, scope.isCheckingScope(receiver) else { return nil }
        return configurationParameters[member.declName.baseName.sourceIdentifierName]
    }

    /// The model's registered State: its fields, how the closure names it, and its preferred start.
    package struct AuthoredStateBinding {
        /// One State field: its declaration, resolved type, authored Swift type, initializer and whether that is a domain.
        package struct Field {
            let field: AuthoredStateField
            package let type: CompiledValueType
            let authored: AuthoredSwiftType?
            let input: ExprSyntax
            let isDomain: Bool
        }
        package init() {}
        var fieldsAreScoped = false
        /// A struct model names its own properties without a receiver: `msgs`, not `state.msgs`.
        var namesFieldsBare = false
        var typeName: String?
        var stateReceiver: String?
        var scopeReceiver: String?
        var configurationReceiver: String?
        var fields: [Field] = []
        /// The default start: each field's closed expression, which the lowerer folds.
        var preferredStart: [(field: String, value: StateExpr)]?
    }

    let authoredState: AuthoredStateBinding
    var authoredFieldsAreScoped: Bool { authoredState.fieldsAreScoped }
    var authoredStateTypeName: String? { authoredState.typeName }
    var authoredStateReceiver: String? { authoredState.stateReceiver }
    var authoredScopeReceiver: String? { authoredState.scopeReceiver }
    var authoredStateFields: [AuthoredStateBinding.Field] { authoredState.fields }
    var initializingStateField: Int?

    func authoredField(_ expression: ExprSyntax, scope: TypedFacadeScope) -> (String, CompiledValueType)? {
        if let position = initializingStateField,
           let call = expression.as(FunctionCallExprSyntax.self), call.arguments.count == 1,
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
           let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "initial",
           let owner = member.base?.as(DeclReferenceExprSyntax.self), owner.baseName.text == authoredStateTypeName,
           !scope.containsBinding(named: owner.baseName.text),
           let argument = call.arguments.first, argument.label == nil,
           let name = generatedFieldName(argument.expression),
           let field = authoredStateFields.prefix(position).first(where: { $0.field.name == name }) {
            return (field.field.name, field.type)
        }
        guard let member = expression.as(MemberAccessExprSyntax.self), member.declName.argumentNames == nil,
              let receiver = member.base?.as(DeclReferenceExprSyntax.self) else { return nil }
        let fields: ArraySlice<AuthoredStateBinding.Field>
        if authoredState.namesFieldsBare, receiver.baseName.tokenKind == .keyword(.self) {
            // An explicit self selects a stored field even when a local shadows its bare name.
            fields = authoredStateFields.prefix(initializingStateField ?? authoredStateFields.count)
        } else {
            guard receiver.baseName.text == authoredStateReceiver, scope.isCheckingScope(receiver) else { return nil }
            fields = authoredStateFields[...]
        }
        let name = member.declName.baseName.sourceIdentifierName
        guard let field = fields.first(where: { $0.field.name.utf8.elementsEqual(name.utf8) }) else { return nil }
        return (field.field.name, field.type)
    }

    var sourceScope = TypedFacadeScope.empty
    var boundedZSequencesMaximumLength: StateExpr?
    var allowsUnboundValueNames = true
    struct SpecBindings {
        var statementMacros: [String: AlgorithmMacroDefinition] = [:]
        var publicActions: [String: ParsedPublicAction] = [:]
        var properties: [String: any ModelProperty] = [:]
        var parameters: [String: ActionBinding] = [:]
        var actions: [String: NamedAction] = [:]
        var atomicSteps: [String: AtomicStep] = [:]
        var instances: [String: FormalModuleInstance] = [:]
        var generatedInstances: [String: ParsedGeneratedModelInstance] = [:]
        var algorithms: [String: (algorithm: Algorithm, copySyntax: DirectCopyParserSyntax?)] = [:]
        var validations: [String: ValidationDeclaration] = [:]
        var fairnessProfiles: [String: FairnessProfileDecl] = [:]
        var symmetries: [String: SymmetrySetDecl] = [:]
        var modules: [String: TLASpec] = [:]
    }
    let importedModules: [String: LinkedDeclarations.FormalModule]
    package enum LinkedLibrary {
        case source(String, formalModule: TLASpec?)
        case declaration(EnumDeclSyntax, formalModule: TLASpec?)
        case ambiguous([String])
        case invalid(String)
    }

    static func readLinkedLibraries(_ sources: [String: LinkedDeclarations.LibrarySource]) -> [String: LinkedLibrary] {
        sources.mapValues {
            switch $0 {
            case .declaration(let source, let formalModule):
                return .source(source, formalModule: formalModule)
            case .ambiguous(let names): return .ambiguous(names)
            }
        }
    }

    var linkedLibraries: [String: LinkedLibrary]
    var linkedLibraryDiagnostic: SourceParseDiagnostic?
    var typedInstances: [String: [String: TypedInstanceOperator]] = [:]
    var reachedLibraryFunctions: [String: [String: FunctionCallExprSyntax]] = [:]
    var specBindings = SpecBindings()
    var requiresFunctionsModule = false
    var algorithmParseFailure: String?
    var algorithmSourceDiagnostic: SourceParseDiagnostic?
    var swiftAssumptionAction: String?
    var swiftOperationAssumptions: [SwiftOperationAssumption] = []
    var fieldIdentitySourceActions: [FieldIdentitySourceAction] = []
    /// The helper functions the model calls, by name. Set before the walk starts and not changed by it.
    var helperSignatures: [String: HelperSignature] = [:]
    /// The linked instances called by the helper currently being decoded, or nil outside a helper body.
    var helperLibraryDependencies: Set<String>?

    /// Swift model bodies and pure helpers use Swift indexing and collection operations. In these bodies,
    /// `values[0]` selects formal sequence element 1, and dictionary reads unwrap with `!`.
    var decodesHelperBody: Bool { helperLibraryDependencies != nil || authoredState.namesFieldsBare }

    /// Every input of the walk. A whole model is parsed through `ModelParser.parse(_:)`; parser tests decode one
    /// expression in a session with a constant environment, unbound-name rule and outer scope of their choosing.
    package init(
        sourceTypes: SourceTypeMetadata = .init(), importedModules: [String: LinkedDeclarations.FormalModule] = [:],
        linkedLibraries: [String: LinkedLibrary] = [:],
        modelTypeName: String? = nil, effectBinding: String? = nil,
        configurationReceiver: String? = nil, configurationFields: [AuthoredStateField] = [],
        authoredState: AuthoredStateBinding = .init(),
        structActions: [StructModelSyntax.ActionMethod] = [], modelDeclaration: StructDeclSyntax? = nil,
        armLocation: ((Syntax, Syntax) -> String?)? = nil,
        invariantLocation: ((Syntax) -> String?)? = nil,
        constants: [ConstantDecl] = [], allowsUnboundValueNames: Bool = true, scope: TypedFacadeScope = .empty
    ) {
        self.importedModules = importedModules
        self.linkedLibraries = linkedLibraries
        self.sourceTypes = sourceTypes
        sourceTypeResolver = SourceTypeResolver(metadata: sourceTypes)
        sourceModelTypeName = modelTypeName
        self.effectBinding = effectBinding
        self.configurationReceiver = authoredState.configurationReceiver ?? configurationReceiver
        self.configurationFields = configurationFields
        self.authoredState = authoredState
        self.structActions = structActions
        primitiveBindings = ModelPrimitiveBindings(model: modelDeclaration)
        self.armLocation = armLocation
        self.invariantLocation = invariantLocation
        self.constants = constants
        self.allowsUnboundValueNames = allowsUnboundValueNames
        sourceScope = scope
    }

    func enumDefinition(named typeName: String) -> SourceEnum? {
        guard case .named(let name) = try? sourceTypeResolver.resolve(typeName) else { return nil }
        return sourceTypes.enums.first { $0.typeName == name }
    }

    private func decodeLocalRecursion(
        _ expression: ExprSyntax,
        scope: TypedFacadeScope
    ) -> StateExpr? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "LetRec",
              let name = extractStringArg(call, index: 0), !name.isEmpty,
              let inputType = call.arguments.first(where: { $0.label?.text == "taking" })?.expression,
              isMetatype(inputType),
              let metatype = inputType.as(MemberAccessExprSyntax.self),
              let inputSpelling = metatype.base?.trimmedDescription,
              let inputShape = try? sourceTypeResolver.resolve(inputSpelling),
              let definition = call.arguments.dropFirst().first(where: { $0.label == nil })?.expression.as(ClosureExprSyntax.self),
              let body = call.arguments.first(where: { $0.label?.text == "in" })?.expression.as(ClosureExprSyntax.self),
              definition.statements.count == 1,
              body.statements.count == 1,
              case .expr(let definitionExpression) = definition.statements.first?.item,
              case .expr(let bodyExpression) = body.statements.first?.item
        else { return nil }

        let definitionParameters = closureParameterNames(in: definition)
        let bodyParameters = closureParameterNames(in: body)
        guard definitionParameters.count == 2, bodyParameters.count == 1 else { return nil }
        let resultShape: CompiledValueType? = { () -> CompiledValueType? in
            guard case .parameterClause(let clause) = definition.signature?.parameterClause,
                  let parameterType = clause.parameters.first?.type?.as(IdentifierTypeSyntax.self),
                  parameterType.name.text == "LocalRecursion",
                  let arguments = parameterType.genericArgumentClause?.arguments,
                  arguments.count == 2
            else { return nil }
            return try? sourceTypeResolver.resolve(
                arguments[arguments.index(after: arguments.startIndex)].argument.trimmedDescription)
        }()

        let domainSyntax = call.arguments.first(where: { $0.label?.text == "over" })?.expression
        let domain = domainSyntax.flatMap { decodeTypedFacadeValue($0, scope: scope) }
        guard domainSyntax == nil || domain != nil else { return nil }

        let inputName = definitionParameters[1]
        let definitionScope = scope
            .extending(recursiveOperator: definitionParameters[0], named: name, resultShape: resultShape)
            .extending(binding: inputName, to: .variable(inputName), shape: inputShape)
        let bodyScope = scope.extending(recursiveOperator: bodyParameters[0],
            named: name, resultShape: resultShape)
        guard let decodedDefinition = decodeTypedFacadeValue(
            definitionExpression, scope: definitionScope
        ) else {
            algorithmParseFailure = algorithmParseFailure
                ?? "LetRec '\(name)' could not decode its recursive body."
            return nil
        }
        guard let decodedBody = decodeTypedFacadeValue(bodyExpression, scope: bodyScope) else {
            algorithmParseFailure = algorithmParseFailure
                ?? "LetRec '\(name)' could not decode its result expression."
            return nil
        }
        return .letIn([LocalOperator(
            name,
            parameters: [inputName],
            domain: domain,
            body: decodedDefinition
        )], decodedBody)
    }

    func isMetatype(_ expression: ExprSyntax) -> Bool {
        guard let member = expression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.sourceIdentifierName == "self",
              member.base != nil
        else { return false }
        return true
    }

    // MARK: - Compact expression decoder

    private func negated(_ operand: StateExpr) -> StateExpr {
        guard case .value(.int(let value)) = operand else { return .negate(operand) }
        let result = 0.subtractingReportingOverflow(value)
        return result.overflow ? .negate(operand) : .value(.int(result.partialValue))
    }

    private func emptyCollection(_ base: StateExpr, type: CompiledValueType?) -> StateExpr {
        if case .array = type { return .equal(.tupleLength(base), .value(.int(0))) }
        return .equal(.cardinality(base), .value(.int(0)))
    }

    func decodeStateExpr(_ expression: ExprSyntax) -> StateExpr? {
        if let input = configurationParameter(expression, in: sourceScope) { return .parameter(input.reference) }
        if let field = authoredField(expression, scope: sourceScope) { return .variable(field.0) }
        if let domain = builtinDomain(expression, scope: sourceScope) { return domain.value }
        if let enabled = decodeStepEnabledness(expression, scope: sourceScope) { return enabled }
        if let integer = SourceIntegerLiteral.value(expression) { return .value(.int(integer)) }
        if let call = expression.as(FunctionCallExprSyntax.self), nominalStructType(call.calledExpression) != nil {
            return decodeNominalRecord(call, scope: sourceScope)
        }
        if let precedingMembers = decodePrecedingFormalMembers(expression) {
            return precedingMembers
        }
        if let controlLocation = decodeControlLocation(expression) {
            return controlLocation
        }
        if let finished = decodeFinishedControlLocation(expression) {
            return finished
        }
        if let sequences = decodeSequenceDomain(expression) {
            return sequences
        }
        if let filledSequence = decodeZeroBasedSequenceFill(expression) {
            return filledSequence
        }
        if let subsets = decodeSubsetDomain(expression) {
            return subsets
        }
        if let functions = decodeBoundedFunctionDomain(expression) {
            return functions
        }
        if let choice = decodeFormalChoice(expression) {
            return choice
        }
        if let filtered = decodeBoundedFilteredDomain(expression) {
            return filtered
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let predicate = decodeCollectionPredicate(call, scope: sourceScope) { return predicate }
        if let boundedQuantifier = decodeQuantifier(expression, scope: sourceScope) {
            return boundedQuantifier
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "If",
           let conditionSyntax = call.arguments.first?.expression,
           let thenSyntax = call.arguments.first(where: { $0.label?.text == "then" })?.expression,
           let elseSyntax = call.arguments.first(where: { $0.label?.text == "else" })?.expression,
           let condition = decodeStateExpr(conditionSyntax),
           let thenValue = decodeStateExpr(thenSyntax),
           let elseValue = decodeStateExpr(elseSyntax) {
            return .ifThenElse(condition, thenValue, elseValue)
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "IntRange",
           let lower = call.arguments.first?.expression,
           let upper = call.arguments.first(where: { $0.label?.text == "through" })?.expression,
           let lowerExpression = decodeStateExpr(lower),
           let upperExpression = decodeStateExpr(upper) {
            return .integerRange(lowerExpression, upperExpression)
        }
        if let typedFacadeExpr = decodeTypedFacadeExpr(expression, scope: sourceScope) {
            return typedFacadeExpr
        }
        if let subscriptCall = expression.as(SubscriptCallExprSyntax.self),
           subscriptCall.arguments.count == 1,
           let function = decodeStateExpr(subscriptCall.calledExpression),
           let argumentSyntax = subscriptCall.arguments.first?.expression,
           let argument = decodeStateExpr(argumentSyntax) {
            return .functionApply(function, argument)
        }
        if expression.is(IntegerLiteralExprSyntax.self) { return nil }
        if let boolLit = expression.as(BooleanLiteralExprSyntax.self) {
            return .value(.bool(boolLit.literal.text == "true"))
        }
        if let stringLit = expression.as(StringLiteralExprSyntax.self) {
            guard let value = stringLit.representedLiteralValue else { return nil }
            return .value(.canonicalSwiftString(value))
        }
        if let ref = expression.as(DeclReferenceExprSyntax.self) {
            let name = ref.baseName.sourceIdentifierName
            if let resolved = constants.value(named: name) { return .value(resolved) }
            return .variable(name)
        }
        if let enumCase = decodeEnumCase(expression) { return enumCase }
        if let member = expression.as(MemberAccessExprSyntax.self),
           let type = terminalTypeName(in: member.base),
           enumDefinition(named: type) != nil {
            return nil
        }
        if let memberAccess = expression.as(MemberAccessExprSyntax.self),
           let base = memberAccess.base,
           let selfExpr = decodeStateExpr(base) {
            let propName = memberAccess.declName.baseName.sourceIdentifierName
            switch propName {
            case "stateExpr": return selfExpr
            case "expr": return selfExpr
            case "cardinality": return .cardinality(selfExpr)
            case "flattened": return .unionAll(selfExpr)
            case "subsets": return .powerSet(selfExpr)
            case "domain": return .domain(selfExpr)
            case "count": return .tupleLength(selfExpr)
            case "head": return .tupleHead(selfExpr)
            case "tail": return .tupleTail(selfExpr)
            case "isEmpty": return emptyCollection(selfExpr, type: typedFacadeValueType(base, scope: sourceScope))
            default: return .recordAccess(selfExpr, propName)
            }
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let memberAccess = call.calledExpression.as(MemberAccessExprSyntax.self) {
            return decodeMethodCall(memberAccess, call)
        }
        if let tuple = expression.as(TupleExprSyntax.self),
           let single = tuple.elements.first?.expression {
            return decodeStateExpr(single)
        }
        if let seq = expression.as(SequenceExprSyntax.self) {
            return decodeInfixExpr(Array(seq.elements))
        }
        if let infix = expression.as(InfixOperatorExprSyntax.self),
           let opText = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text,
           let lhs = decodeStateExpr(infix.leftOperand),
           let rhs = decodeStateExpr(infix.rightOperand) {
            return applyInfixOp(opText, lhs, rhs)
        }
        if let prefix = expression.as(PrefixOperatorExprSyntax.self) {
            let operand = decodeStateExpr(prefix.expression)
            if prefix.operator.text == "!", let operand { return .not(operand) }
            if prefix.operator.text == "+", isSwiftIntegerSyntax(expression) { return operand }
            if prefix.operator.text == "-", let operand {
                return negated(operand)
            }
        }
        return nil
    }

    /// Parses `Domain.all.members(before: process)` as the finite formal set
    /// of members declared before a process.
    private func decodePrecedingFormalMembers(
        _ expression: ExprSyntax,
        scope: TypedFacadeScope = .empty
    ) -> StateExpr? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.sourceIdentifierName == "members",
              let base = call.calledExpression.as(MemberAccessExprSyntax.self)?.base,
              let domain = finiteAlgorithmDomain(base),
              let currentSyntax = call.arguments.first(where: { $0.label?.text == "before" })?.expression,
              let current = decodeTypedFacadeValue(currentSyntax, scope: scope)
        else { return nil }

        var preceding = StateExpr.setLiteral([])
        for (index, candidate) in domain.values.enumerated().reversed() {
            preceding = .ifThenElse(
                .equal(current, .value(candidate)),
                .setLiteral(domain.values.prefix(index).map(StateExpr.value)),
                preceding
            )
        }
        return preceding
    }

    /// Parses `At(Label.name, process)`, keeping the lowered `pc` variable
    /// private to the builder and macro implementation.
    private func decodeControlLocation(
        _ expression: ExprSyntax,
        scope: TypedFacadeScope = .empty
    ) -> StateExpr? {
        guard let call = expression.as(FunctionCallExprSyntax.self) else { return nil }
        if let method = call.calledExpression.as(MemberAccessExprSyntax.self),
           method.declName.baseName.sourceIdentifierName == "isAt" {
            guard let receiver = method.base,
                  let first = call.arguments.first, first.label?.text == "anyOf",
                  let labelType = first.expression.as(MemberAccessExprSyntax.self)?.base,
                  let type = Self.sourceTypePath(labelType)?.joined(separator: "."),
                  let labels = enumDefinition(named: type),
                  let process = decodeTypedFacadeValue(receiver, scope: scope),
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty
            else { return nil }
            let pc = StateExpr.functionApply(.programCounter, process)
            var result: StateExpr?
            for (index, argument) in call.arguments.enumerated() {
                guard index == 0 || argument.label == nil,
                      let member = argument.expression.as(MemberAccessExprSyntax.self),
                      member.base == nil || member.base.flatMap(Self.sourceTypePath)?.joined(separator: ".") == type,
                      case .string(let raw) = labels.value(named: member.declName.baseName.sourceIdentifierName)
                else { return nil }
                let at = StateExpr.equal(pc, .controlLocation(.init(raw)))
                result = result.map { .or($0, at) } ?? at
            }
            return result
        }
        guard call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "At",
              call.arguments.count == 2,
              let label = registeredStringEnumCase(call.arguments.first?.expression),
              let processSyntax = call.arguments.dropFirst().first?.expression,
              let process = decodeTypedFacadeValue(processSyntax, scope: scope)
        else { return nil }
        return .equal(
            .functionApply(.programCounter, process),
            .controlLocation(.init(label))
        )
    }

    /// Lowers sequential and process-family completion predicates to the
    /// compiler-owned program counter.
    private func decodeFinishedControlLocation(
        _ expression: ExprSyntax,
        scope: TypedFacadeScope = .empty
    ) -> StateExpr? {
        guard let call = expression.as(FunctionCallExprSyntax.self) else { return nil }
        guard call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "Finished"
        else { return nil }

        if call.arguments.isEmpty {
            return .equal(.programCounter, .controlLocation(.done))
        }
        guard call.arguments.count == 1,
              let processSyntax = call.arguments.first?.expression,
              let process = decodeTypedFacadeValue(processSyntax, scope: scope)
        else { return nil }
        return .equal(
            .functionApply(.programCounter, process),
            .controlLocation(.done)
        )
    }

    func registeredStringEnumCase(_ expression: ExprSyntax?) -> String? {
        guard let access = expression?.as(MemberAccessExprSyntax.self), let base = access.base,
              let path = Self.sourceTypePath(base) else { return nil }
        let name = access.declName.baseName.sourceIdentifierName
        guard case .string(let label) = enumDefinition(named: path.joined(separator: "."))?.value(named: name)
        else { return nil }
        return label
    }

    private func builtinDomain(_ expression: ExprSyntax, scope: TypedFacadeScope)
        -> (value: StateExpr, type: CompiledValueType)? {
        guard let member = expression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.sourceIdentifierName == "all",
              let base = member.base?.as(DeclReferenceExprSyntax.self),
              scope.value(for: base) == nil else { return nil }
        switch base.baseName.sourceIdentifierName {
        case "Int": return (Int.all.stateExpr, .set(.int))
        case "String", "FormalString": return (FormalString.all.stateExpr, .set(.string))
        case "Bool": return (Bool.all.stateExpr, .set(.bool))
        default: return nil
        }
    }

    private func decodeSequenceDomain(
        _ expression: ExprSyntax,
        scope: TypedFacadeScope = .empty
    ) -> StateExpr? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName,
              let kind = BoundedSequenceKind(rawValue: name),
              let memberSyntax = call.arguments.first(where: { $0.label?.text == "of" })?.expression,
              let memberSet = finiteAlgorithmDomain(memberSyntax).map({
                  StateExpr.setLiteral($0.values.map(StateExpr.value))
              }) ?? decodeTypedFacadeValue(memberSyntax, scope: scope)
        else { return nil }
        if call.arguments.count == 1, kind == .sequences {
            return .sequenceSet(memberSet)
        }
        guard call.arguments.count == 2,
              let lengthSyntax = call.arguments.first(where: { $0.label?.text == "lengths" })?.expression
        else { return nil }
        if let lengths = parseIntegerClosedRange(lengthSyntax) {
            return formalSequenceDomain(elements: memberSet, lengths: lengths, kind: kind)
        }
        guard let lengths = decodeTypedFacadeValue(lengthSyntax, scope: scope) else { return nil }
        return formalSequenceDomain(elements: memberSet, lengths: lengths, kind: kind)
    }

    /// Parses `ZeroBasedSequence<Element>.filled(length:with:)` into its
    /// TLA+ function literal.
    private func decodeZeroBasedSequenceFill(
        _ expression: ExprSyntax,
        scope: TypedFacadeScope = .empty
    ) -> StateExpr? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              let access = call.calledExpression.as(MemberAccessExprSyntax.self),
              access.declName.baseName.sourceIdentifierName == "filled",
              let base = access.base,
              typedFacadeType(base)?.name == "ZeroBasedSequence",
              let lengthSyntax = call.arguments.first(where: { $0.label?.text == "length" })?.expression,
              let valueSyntax = call.arguments.first(where: { $0.label?.text == "with" })?.expression,
              let length = decodeTypedFacadeValue(lengthSyntax, scope: scope),
              let value = decodeTypedFacadeValue(valueSyntax, scope: scope)
        else { return nil }
        return formalZeroBasedSequence(length: length, repeating: value)
    }

    private func decodeSubsetDomain(
        _ expression: ExprSyntax,
        scope: TypedFacadeScope = .empty
    ) -> StateExpr? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName,
              name == "Subsets" || name == "NonEmptySubsets"
        else { return nil }
        guard let valuesSyntax = call.arguments.first(where: { $0.label?.text == "of" })?.expression,
              let values = decodeTypedFacadeValue(valuesSyntax, scope: scope)
        else {
            algorithmParseFailure = "Subsets could not decode its formal set."
            return nil
        }
        let subsets = StateExpr.powerSet(values)
        guard name == "NonEmptySubsets" else { return subsets }
        return .setDifference(subsets, .setLiteral([.setLiteral([])]))
    }

    private func decodeBoundedFunctionDomain(
        _ expression: ExprSyntax,
        scope: TypedFacadeScope = .empty
    ) -> StateExpr? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              compilerGrammarName(in: call.calledExpression) == "Functions"
        else { return nil }
        guard call.arguments.map({ $0.label?.text }) == ["from", "to"],
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
        guard let domainSyntax = call.arguments.first(where: { $0.label?.text == "from" })?.expression,
              let domain = decodeTypedFacadeValue(domainSyntax, scope: scope)
        else {
            algorithmParseFailure = "Functions requires a typed finite set domain."
            return nil
        }
        guard let rangeSyntax = call.arguments.first(where: { $0.label?.text == "to" })?.expression,
              let range = decodeTypedFacadeValue(rangeSyntax, scope: scope)
        else {
            algorithmParseFailure = "Functions could not decode its formal result domain."
            return nil
        }
        return .functionSet(domain, range)
    }

    private func decodeFormalChoice(_ expression: ExprSyntax, scope: TypedFacadeScope = .empty) -> StateExpr? {
        let canonicalBinding = structuralBinderName(.expression, of: expression)
        guard let call = expression.as(FunctionCallExprSyntax.self),
              call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "Select",
              let candidatesSyntax = call.arguments.first(where: { $0.label?.text == "from" })?.expression,
              let candidates = decodeTypedFacadeValue(candidatesSyntax, scope: scope),
              let closure = call.trailingClosure
                ?? call.arguments.first(where: { $0.label?.text == "matching" })?.expression.as(ClosureExprSyntax.self),
              closureParameterNames(in: closure).count == 1 || closure.signature?.parameterClause == nil,
              closure.statements.count == 1,
              case .expr(let predicateSyntax) = closure.statements.first?.item,
              let predicate = decodeTypedFacadeValue(
                predicateSyntax,
                scope: scope.extending(binding: closureParameterNames(in: closure).first ?? "$0", to: .variable(canonicalBinding),
                    shape: typedFacadeValueType(candidatesSyntax, scope: scope)?.selectedElement)
              )
        else { return nil }
        let preferredType: _SelectionResultTypeHint? = switch typedFacadeValueType(candidatesSyntax, scope: scope)?.selectedElement {
        case .int: .init(.integer)
        case .bool: .init(.boolean)
        default: nil
        }
        return .choose(candidates, canonicalBinding, predicate, preferredType: preferredType)
    }

    private func decodeBoundedFilteredDomain(
        _ expression: ExprSyntax, scope: TypedFacadeScope = .empty
    ) -> StateExpr? {
        let canonicalBinding = structuralBinderName(.expression, of: expression)
        guard let call = expression.as(FunctionCallExprSyntax.self),
              call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "Where"
        else { return nil }
        guard let candidatesSyntax = call.arguments.first?.expression,
              let candidates = decodeTypedFacadeValue(candidatesSyntax, scope: scope)
        else {
            algorithmParseFailure = algorithmParseFailure ?? "Where could not decode its candidate domain."
            return nil
        }
        guard let closure = call.trailingClosure,
              closureParameterNames(in: closure).count == 1,
              let parameter = closureParameterNames(in: closure).first,
              closure.statements.count == 1,
              case .expr(let predicateSyntax) = closure.statements.first?.item,
              let predicate = decodeTypedFacadeValue(
                predicateSyntax,
                scope: scope.extending(binding: parameter, to: .variable(canonicalBinding),
                    shape: typedFacadeValueType(candidatesSyntax, scope: scope)?.selectedElement)
              )
        else {
            algorithmParseFailure = "Where requires one parameter and one decodable predicate expression."
            return nil
        }
        return .setFilter(
            candidates,
            canonicalBinding,
            predicate
        )
    }

    private func decodeQuantifier(
        _ expression: ExprSyntax,
        scope: TypedFacadeScope = .empty
    ) -> StateExpr? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              call.additionalTrailingClosures.isEmpty else { return nil }

        let arguments: [LabeledExprSyntax] = call.arguments.filter { !["file", "line", "column"].contains($0.label?.text ?? "") }
        let name: String
        let domains: [ExprSyntax]
        var sequencePredicate: CollectionPredicateKind?
        let closure: ClosureExprSyntax
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           let kind = CollectionPredicateKind(rawValue: member.declName.baseName.sourceIdentifierName),
           let receiver = member.base {
            if arguments.isEmpty, let trailing = call.trailingClosure {
                closure = trailing
            } else if call.trailingClosure == nil, arguments.count == 1, let argument = arguments.first,
                      argument.label?.text == (kind == .contains ? "where" : nil),
                      let explicit = argument.expression.as(ClosureExprSyntax.self) {
                closure = explicit
            } else { return nil }
            name = kind == .contains ? "Exists" : "ForAll"
            if case .array = typedFacadeValueType(receiver, scope: scope) {
                sequencePredicate = kind
            }
            domains = [receiver]
        } else {
            guard let trailing = call.trailingClosure else { return nil }
            closure = trailing
            guard let constructor = compilerGrammarName(in: call.calledExpression),
                  constructor == "ForAll" || constructor == "Exists" else { return nil }
            let labels = arguments.map { $0.label?.text }
            guard labels == [nil] || labels == ["in"] || labels == ["in", "and"] else { return nil }
            name = constructor
            domains = arguments.map(\.expression)
        }
        let parameters = closureParameterNames(in: closure)
        guard parameters.isEmpty || parameters.count == domains.count,
              Set(parameters.filter { $0 != "_" }).count == parameters.filter({ $0 != "_" }).count else { return nil }
        var bodyScope = scope
        var bindings: [(domain: StateExpr, name: String)] = []
        for (index, domainSyntax) in domains.enumerated() {
            guard let domain = finiteAlgorithmDomain(domainSyntax).map({
                StateExpr.setLiteral($0.values.map(StateExpr.value))
            }) ?? decodeTypedFacadeValue(domainSyntax, scope: scope) else {
                algorithmParseFailure = algorithmParseFailure
                    ?? "\(name) could not decode domain '\(domainSyntax.trimmedDescription)'."
                return nil
            }
            let sourceName = parameters.isEmpty ? "$\(index)" : parameters[index]
            let binder = bodyScope.binderName(for: sourceName, in: closure, ordinal: index)
            bodyScope = bodyScope.extending(binding: sourceName, to: .variable(binder),
                shape: typedFacadeValueType(domainSyntax, scope: scope)?.selectedElement)
            bindings.append((domain, binder))
        }
        var tested: StateExpr?
        if let conditional = Self.variantConditional(closure) {
            guard let value = decodeVariantConditional(conditional, scope: bodyScope) else {
                algorithmParseFailure = algorithmParseFailure ?? "\(name) could not decode its pattern test."
                return nil
            }
            tested = value
        }
        guard var predicate = tested ?? scopedClosureResult(closure, scope: bodyScope).flatMap({ bodySyntax, predicateScope in
            decodeTypedFacadeValue(bodySyntax, scope: predicateScope)
        }) else {
            algorithmParseFailure = algorithmParseFailure ?? "\(name) could not decode its predicate."
            return nil
        }
        if let sequencePredicate, let sequence = bindings.first {
            return formalSequenceTraversal(sequencePredicate == .allSatisfy ? .allSatisfy : .contains, sequence.domain, parameter: sequence.name, body: predicate)
        }
        for binding in bindings.reversed() {
            predicate = name == "ForAll"
                ? .forAll(binding.domain, binding.name, predicate)
                : .exists(binding.domain, binding.name, predicate)
        }
        return predicate
    }

    func scopedClosureResult(_ closure: ClosureExprSyntax, scope: TypedFacadeScope) -> (ExprSyntax, TypedFacadeScope)? {
        guard let finalStatement = closure.statements.last else { return nil }
        var bodyScope = scope
        for statement in closure.statements.dropLast() {
            guard let declaration = statement.item.as(VariableDeclSyntax.self),
                  let binding = parseFormalLet(declaration, scope: bodyScope) else { return nil }
            bodyScope = bodyScope.extending(binding: binding.name, to: binding.value, shape: binding.shape)
        }
        let bodySyntax: ExprSyntax?
        if let returned = finalStatement.item.as(ReturnStmtSyntax.self) {
            bodySyntax = returned.expression
        } else if closure.statements.count == 1, case .expr(let expression) = finalStatement.item {
            bodySyntax = expression
        } else if closure.statements.count == 1, let expression = finalStatement.item.as(ExpressionStmtSyntax.self)?.expression {
            // A `switch` or `if` expression is the closure's one statement.
            bodySyntax = expression
        } else {
            return nil
        }
        return bodySyntax.map { ($0, bodyScope) }
    }

    private func isArrayOperand(_ operand: ExprSyntax, scope: TypedFacadeScope) -> Bool {
        guard decodesHelperBody else { return false }
        if operand.is(ArrayExprSyntax.self) { return true }
        if case .array = typedFacadeValueType(operand, scope: scope) { return true }
        return false
    }

    func decodeTypedInfix(
        _ elements: [ExprSyntax], scope: TypedFacadeScope, expectedEnumType: String? = nil
    ) -> StateExpr? {
        decodeInfixExpr(elements, expectedEnumType: expectedEnumType,
            enumType: { self.typedFacadeValueType($0, scope: scope)?.enumerationType },
            isArray: { self.isArrayOperand($0, scope: scope) },
            processPositionComparison: { self.decodeProcessPositionComparison($0, $1, $2, scope: scope) }
        ) { operand, type in
            decodeTypedFacadeValue(operand, scope: scope, expectedEnumType: type)
        }
    }

    func decodeTypedFacadeExpr(
        _ expression: ExprSyntax,
        scope: TypedFacadeScope,
        expectedEnumType: String? = nil
    ) -> StateExpr? {
        if let checking = decodeCheckingExpression(expression, scope: scope) { return checking }
        if let domain = builtinDomain(expression, scope: scope) { return domain.value }
        // Resolve the complete owner before a local enum named Int can claim Swift.Int.min or .max.
        if let integer = decodeSwiftIntegerBound(expression, scope: scope) { return .value(.int(integer)) }
        if let member = expression.as(MemberAccessExprSyntax.self),
           let type = terminalTypeName(in: member.base), enumDefinition(named: type) != nil {
            if let domain = finiteAlgorithmDomain(expression) {
                return .value(.set(Set(domain.values)))
            }
            return decodeEnumCase(expression, expectedType: expectedEnumType)
        }
        // SwiftSyntax represents a parenthesized expression as a one-element
        // tuple. Keep decoding through the typed path so scoped facade values
        // such as `current.expr` retain their lexical scope.
        if let tuple = expression.as(TupleExprSyntax.self),
           tuple.elements.count == 1,
           let value = tuple.elements.first?.expression {
            return decodeTypedFacadeValue(value, scope: scope, expectedEnumType: expectedEnumType)
        }
        if let conditional = Self.swiftConditional(expression) {
            guard let condition = decodeTypedFacadeValue(conditional.condition, scope: scope),
                  let yes = decodeTypedFacadeValue(conditional.then, scope: scope, expectedEnumType: expectedEnumType),
                  let no = decodeTypedFacadeValue(conditional.else, scope: scope, expectedEnumType: expectedEnumType) else {
                algorithmParseFailure = algorithmParseFailure ?? "A conditional `c ? a : b` could not decode a part."
                return nil
            }
            return .ifThenElse(condition, yes, no)
        }
        if let sequence = expression.as(SequenceExprSyntax.self) {
            return decodeTypedInfix(Array(sequence.elements), scope: scope, expectedEnumType: expectedEnumType)
        }
        if let infix = expression.as(InfixOperatorExprSyntax.self),
           let operation = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text,
           let comparison = decodeProcessPositionComparison(operation, infix.leftOperand, infix.rightOperand, scope: scope) {
            return comparison
        }
        if let infix = expression.as(InfixOperatorExprSyntax.self),
           let operation = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text,
           let lhs = decodeTypedFacadeValue(
                infix.leftOperand,
                scope: scope,
                expectedEnumType: typedFacadeValueType(infix.rightOperand, scope: scope)?.enumerationType
           ),
           let rhs = decodeTypedFacadeValue(
                infix.rightOperand,
                scope: scope,
                expectedEnumType: typedFacadeValueType(infix.leftOperand, scope: scope)?.enumerationType
           ) {
            if operation == "+", isArrayOperand(infix.leftOperand, scope: scope) || isArrayOperand(infix.rightOperand, scope: scope) {
                return .tupleConcatenate(lhs, rhs)
            }
            return applyInfixOp(operation, lhs, rhs)
        }
        if let prefix = expression.as(PrefixOperatorExprSyntax.self),
           let operand = decodeTypedFacadeValue(prefix.expression, scope: scope) {
            switch prefix.operator.text {
            case "!": return .not(operand)
            case "-": return negated(operand)
            case "+" where isSwiftIntegerSyntax(expression, scope: scope): return operand
            default: return nil
            }
        }
        if decodesHelperBody, let unwrap = expression.as(ForceUnwrapExprSyntax.self),
           let subscriptCall = unwrap.expression.as(SubscriptCallExprSyntax.self),
           case .dictionary = typedFacadeValueType(subscriptCall.calledExpression, scope: scope) {
            return decodeTypedFacadeValue(unwrap.expression, scope: scope)
        }
        if let subscriptCall = expression.as(SubscriptCallExprSyntax.self) {
            guard subscriptCall.arguments.count == 1,
                  let base = decodeTypedFacadeValue(subscriptCall.calledExpression, scope: scope),
                  let selector = subscriptCall.arguments.first?.expression else { return nil }
            return typedSelection(
                of: base, type: typedFacadeValueType(subscriptCall.calledExpression, scope: scope),
                at: selector, scope: scope)?.value
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            return decodeTypedMember(member, scope: scope)
        }
        if let reference = expression.as(DeclReferenceExprSyntax.self),
           let value = scope.value(for: reference) {
            return value
        }
        guard let call = expression.as(FunctionCallExprSyntax.self) else { return nil }
        return decodeTypedFacadeOperation(call, scope: scope, expectedEnumType: expectedEnumType)
    }

    private func decodeTypedMember(_ member: MemberAccessExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        if let baseSyntax = member.base,
           let base = decodeTypedFacadeValue(baseSyntax, scope: scope) {
            let baseType = typedFacadeValueType(baseSyntax, scope: scope)
            if let fields = baseType?.recordFields,
               let field = fields.first(where: { $0.name == member.declName.baseName.sourceIdentifierName }) {
                return .recordAccess(base, field.name)
            }
            if let projection = tupleProperty(member, baseType: baseType) {
                return .tupleAccess(base, projection.position)
            }
            switch member.declName.baseName.sourceIdentifierName {
            case "raw", "stateExpr", "expr": return base
            case "rawValue":
                guard let name = baseType?.enumerationType,
                      let cases = enumDefinition(named: name)?.stringRawValues else { return nil }
                return base.stringRawValue(cases: cases)
            case "keys":
                guard case .dictionary = baseType else { return nil }
                return .domain(base)
            case "values" where decodesHelperBody:
                // Plain Swift `dict.values` read as a collection: the set of the dictionary's values.
                guard case .dictionary = baseType else { return nil }
                let key = structuralBinderName(.expression, of: member)
                return .setMap(.functionApply(base, .variable(key)), key, .domain(base))
            case "recordFields": return .domain(base)
            case "count":
                switch baseType {
                case .set: return .cardinality(base)
                case .array: return .tupleLength(base)
                case .dictionary: return .cardinality(.domain(base))
                default: return nil
                }
            case "cardinality": return .cardinality(base)
            case "flattened": return .unionAll(base)
            case "domain": return .domain(base)
            case "head": return .tupleHead(base)
            case "tail": return .tupleTail(base)
            case "range":
                return .operatorApplication(.reference("Range", arity: 1), [.value(base)])
            case "isEmpty": return emptyCollection(base, type: baseType)
            case "subsets": return .powerSet(base)
            default: break
            }
            if baseType == nil {
                return .recordAccess(base, member.declName.baseName.sourceIdentifierName)
            }
        }
        if member.declName.baseName.sourceIdentifierName == "empty",
           typedFacadeType(member.base)?.name == "PartialFunction" {
            return .value(.function([:]))
        }
        return nil
    }

    private func decodeTypedFacadeOperation(
        _ call: FunctionCallExprSyntax,
        scope: TypedFacadeScope,
        expectedEnumType: String?
    ) -> StateExpr? {
        let expression = ExprSyntax(call)
        if let operation = typedInstanceOperator(call, scope: scope) {
            return decodeTypedInstanceCall(call, operation: operation, scope: scope)
        }
        if let helperCall = decodeHelperFunctionCall(call, scope: scope) { return helperCall }
        if let arguments = zSequenceWordsArguments(call, scope: scope) {
            return decodeZSequenceWords(arguments, at: call, scope: scope)
        }
        if let value = decodeZSequencesCall(call, decode: { decodeTypedFacadeValue($0, scope: scope) }) {
            return value
        }
        if let sequences = decodeSequenceDomain(expression, scope: scope) {
            return sequences
        }
        if let family = decodeProcessLocalFamily(call) {
            return family
        }
        if let choice = decodeFormalChoice(expression, scope: scope) { return choice }
        if let filtered = decodeBoundedFilteredDomain(expression, scope: scope) { return filtered }
        if let predicate = decodeCollectionPredicate(call, scope: scope) { return predicate }
        if let quantifier = decodeQuantifier(expression, scope: scope) {
            return quantifier
        }
        if let controlLocation = decodeControlLocation(expression, scope: scope) {
            return controlLocation
        }
        if let finished = decodeFinishedControlLocation(expression, scope: scope) {
            return finished
        }
        if let precedingMembers = decodePrecedingFormalMembers(expression, scope: scope) {
            return precedingMembers
        }
        if let subsets = decodeSubsetDomain(expression, scope: scope) {
            return subsets
        }
        if let functions = decodeBoundedFunctionDomain(expression, scope: scope) {
            return functions
        }
        if compilerGrammarName(in: call.calledExpression) == "RandomSubset",
           call.arguments.map({ $0.label?.text }) == ["upTo", "from"],
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
           let countArgument = call.arguments.first,
           let domainArgument = call.arguments.dropFirst().first,
           let count = decodeTypedFacadeValue(countArgument.expression, scope: scope),
           let domain = decodeTypedFacadeValue(domainArgument.expression, scope: scope) {
            return .randomSubset(count, domain)
        }
        if compilerGrammarName(in: call.calledExpression) == (decodesHelperBody ? "randomElement" : "RandomElement"),
           call.arguments.count == 1,
           call.arguments.first?.label?.text == "from",
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
           let argument = call.arguments.first,
           let domain = decodeTypedFacadeValue(argument.expression, scope: scope) {
            return .randomElement(domain)
        }
        if let reference = call.calledExpression.as(DeclReferenceExprSyntax.self),
           let function = scope.value(for: reference),
           call.arguments.count == 1,
           let argument = call.arguments.first.flatMap({
               decodeTypedFacadeValue($0.expression, scope: scope)
           }) {
            return .functionApply(function, argument)
        }
        if compilerGrammarName(in: call.calledExpression) == (decodesHelperBody ? "printValue" : "Print"),
           call.arguments.count == 2, call.arguments.first?.label == nil,
           call.arguments.last?.label?.text == "returning",
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
           let first = call.arguments.first, let last = call.arguments.last,
           let value = decodeTypedFacadeValue(first.expression, scope: scope),
           let result = decodeTypedFacadeValue(last.expression, scope: scope) {
            return .printReturning(value, result)
        }
        if compilerGrammarName(in: call.calledExpression) == (decodesHelperBody ? "printValue" : "PrintT"),
           call.arguments.count == 1, call.arguments.first?.label == nil,
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
           let value = call.arguments.first.flatMap({
               decodeTypedFacadeValue($0.expression, scope: scope)
           }) {
            return .printT(value)
        }
        if call.arguments.isEmpty,
           let access = call.calledExpression.as(MemberAccessExprSyntax.self),
           ["first", "second", "third", "fourth", "fifth", "head", "tail"].contains(access.declName.baseName.sourceIdentifierName),
           let baseSyntax = access.base,
           let base = decodeTypedFacadeValue(baseSyntax, scope: scope) {
            switch access.declName.baseName.sourceIdentifierName {
            case "first": return .tupleAccess(base, 1)
            case "second": return .tupleAccess(base, 2)
            case "third": return .tupleAccess(base, 3)
            case "fourth": return .tupleAccess(base, 4)
            case "fifth": return .tupleAccess(base, 5)
            case "head": return .tupleHead(base)
            case "tail": return .tupleTail(base)
            default: break
            }
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           terminalTypeName(in: member.base) == "StateExpr",
           member.declName.baseName.sourceIdentifierName == "operatorApplication",
           call.arguments.count == 2, call.arguments.allSatisfy({ $0.label == nil }),
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
           let operation = decodeFormalOperator(call.arguments[call.arguments.startIndex].expression),
           let argumentArray = call.arguments[call.arguments.index(after: call.arguments.startIndex)]
            .expression.as(ArrayExprSyntax.self) {
            let arguments = argumentArray.elements.compactMap {
                decodeFormalCallArgument(
                    $0.expression,
                    valueDecoder: { self.decodeTypedFacadeValue($0, scope: scope) }
                )
            }
            guard arguments.count == argumentArray.elements.count else { return nil }
            return .operatorApplication(operation, arguments)
        }
        // `Expr` is a phantom wrapper with an inferred or explicit type. Its value follows
        // the formal-expression parser path, including canonical formal
        // operator application spelling.
        if compilerGrammarName(in: call.calledExpression) == "Expr",
           call.arguments.count == 1,
           let value = call.arguments.first?.expression {
            let enumType = typedFacadeType(call.calledExpression)?.terminalArgumentName(at: 0)
            return decodeTypedFacadeValue(value, scope: scope)
                ?? enumType.flatMap { typeName in
                    guard let member = value.as(MemberAccessExprSyntax.self),
                          member.base == nil,
                          let formalValue = enumDefinition(named: typeName)?
                            .value(named: member.declName.baseName.sourceIdentifierName)
                    else { return nil }
                    return .value(formalValue)
                }
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           member.base == nil,
           member.declName.baseName.sourceIdentifierName == "variable",
           let name = extractStringArg(call, index: 0) {
            return .variable(name)
        }
        if let localRecursion = decodeLocalRecursion(expression, scope: scope) {
            return localRecursion
        }
        return decodeTypedConstructor(call, scope: scope, expectedEnumType: expectedEnumType)
    }

    private func decodeTypedConstructor(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope,
                                        expectedEnumType: String?) -> StateExpr? {
        // `IntRange` occurs inside scoped typed expressions as well as at the
        // top level.  Decode both bounds here so closure bindings such as a
        // local-recursion argument remain available to the upper bound.
        if call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "IntRange",
           let lowerSyntax = call.arguments.first?.expression,
           let upperSyntax = call.arguments.first(where: { $0.label?.text == "through" })?.expression,
           let lower = decodeTypedFacadeValue(lowerSyntax, scope: scope),
           let upper = decodeTypedFacadeValue(upperSyntax, scope: scope) {
            return .integerRange(lower, upper)
        }
        if call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "SequenceMapping",
           let lengthSyntax = call.arguments.first(where: { $0.label?.text == "length" })?.expression,
           let length = decodeTypedFacadeValue(lengthSyntax, scope: scope),
           let closure = call.trailingClosure,
           let parameter = closureParameterNames(in: closure).first,
           closureParameterNames(in: closure).count == 1,
           closure.statements.count == 1,
           case .expr(let bodySyntax) = closure.statements.first?.item {
            let binder = structuralBinderName(.expression, of: closure)
            let bodyScope = scope.extending(binding: parameter, to: .variable(binder), shape: .int)
            guard let body = decodeTypedFacadeValue(bodySyntax, scope: bodyScope) else { return nil }
            return .sequenceFromFunction(
                .functionLiteral(.integerRange(.int(1), length), binder, body))
        }
        // `OneOf` alternatives retain their underlying TLA+ value.
        if let access = call.calledExpression.as(MemberAccessExprSyntax.self),
           access.base?.as(DeclReferenceExprSyntax.self) != nil,
           ["first", "second"].contains(access.declName.baseName.sourceIdentifierName),
           call.arguments.count == 1,
           let value = call.arguments.first?.expression {
            return decodeTypedFacadeValue(value, scope: scope)
        }
        if (typedFacadeType(call.calledExpression)?.name == "FormalCall"
             || call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "FormalCall") {
            let argumentsSyntax = Array(call.arguments).filter { $0.label?.text != "as" }
            guard let name = argumentsSyntax.first?.expression.as(StringLiteralExprSyntax.self)?
                .representedLiteralValue
            else { return nil }
            let arguments = argumentsSyntax.dropFirst().compactMap {
                decodeTypedFacadeValue($0.expression, scope: scope)
            }
            guard arguments.count == argumentsSyntax.count - 1 else { return nil }
            return projectImportedRecord(.operatorApplication(
                .reference(name, arity: arguments.count), arguments.map(FormalCallArgument.value)
            ), call: call)
        }
        if call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "Range",
           call.arguments.count == 1,
           let value = decodeTypedFacadeValue(call.arguments[call.arguments.startIndex].expression, scope: scope) {
            return .operatorApplication(.reference("Range", arity: 1), [.value(value)])
        }
        if call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "InjectiveSequence",
           let valuesSyntax = call.arguments.first(where: { $0.label?.text == "from" })?.expression,
           let values = decodeTypedFacadeValue(valuesSyntax, scope: scope) {
            return .choose(
                .functionSet(.integerRange(.int(1), .cardinality(values)), values),
                "f",
                .operatorApplication(.reference("IsInjective", arity: 1), [.value(.variable("f"))])
            )
        }
        if (typedFacadeType(call.calledExpression)?.name == "ModuleCall"
             || call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "ModuleCall"),
           call.arguments.count >= 2 {
            let argumentsSyntax = Array(call.arguments).filter { $0.label?.text != "as" }
            guard argumentsSyntax.count >= 2 else { return nil }
            guard let instance = argumentsSyntax[0].expression.as(StringLiteralExprSyntax.self)?
                .representedLiteralValue,
                  let operation = argumentsSyntax[1].expression.as(StringLiteralExprSyntax.self)?
                    .representedLiteralValue
            else { return nil }
            let arguments = argumentsSyntax.dropFirst(2).compactMap {
                decodeTypedFacadeValue($0.expression, scope: scope)
            }
            guard arguments.count == argumentsSyntax.count - 2 else { return nil }
            return projectImportedRecord(.operatorApplication(
                .reference("\(instance)!\(operation)", arity: arguments.count),
                arguments.map(FormalCallArgument.value)
            ), call: call)
        }
        if let tupleCall = tupleCallKind(call), let expressions = tupleArguments(call, kind: tupleCall) {
            let values = expressions.compactMap { decodeTypedFacadeValue($0, scope: scope) }
            guard values.count == expressions.count else { return nil }
            if tupleCall.initializer, decodesHelperBody,
               case .tuple(let fields) = plainTupleType(call, arguments: expressions, scope: scope),
               let first = fields.first, fields.allSatisfy({ $0 == first }),
               let view = plainTupleShape(.tuple(fields)) {
                // Homogeneous members also form one fixed-arity tuple when Swift wrote Pair, Triple, etc.
                return .assertView(.tupleLiteral(values), view)
            }
            let literals = values.compactMap { value -> TLAValue? in
                if case .value(let literal) = value { return literal }
                return nil
            }
            return literals.count == values.count ? .value(.tuple(literals)) : .tupleLiteral(values)
        }
        // `If` is a freestanding Swift-shaped formal value constructor. Parse
        // it here, before falling back to the untyped decoder, so a value
        // bound by `Function.mapping` or `With` remains in scope.
        if call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "If",
           let conditionSyntax = call.arguments.first?.expression,
           let thenSyntax = call.arguments.first(where: { $0.label?.text == "then" })?.expression,
           let elseSyntax = call.arguments.first(where: { $0.label?.text == "else" })?.expression {
            guard let condition = decodeTypedFacadeValue(conditionSyntax, scope: scope) else {
                algorithmParseFailure = algorithmParseFailure ?? "If could not decode its condition."
                return nil
            }
            guard let thenValue = decodeTypedFacadeValue(
                thenSyntax, scope: scope, expectedEnumType: expectedEnumType) else {
                algorithmParseFailure = algorithmParseFailure ?? "If could not decode its then value."
                return nil
            }
            guard let elseValue = decodeTypedFacadeValue(
                elseSyntax, scope: scope, expectedEnumType: expectedEnumType) else {
                algorithmParseFailure = algorithmParseFailure ?? "If could not decode its else value."
                return nil
            }
            return .ifThenElse(condition, thenValue, elseValue)
        }
        if call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "Fold",
           let sequenceSyntax = call.arguments.first?.expression,
           let initialSyntax = call.arguments.first(where: { $0.label?.text == "startingWith" })?.expression,
           let sequence = decodeTypedFacadeValue(sequenceSyntax, scope: scope),
           let initial = decodeTypedFacadeValue(initialSyntax, scope: scope),
           let closure = call.trailingClosure,
           closure.statements.count == 1,
           case .expr(let bodySyntax) = closure.statements.first?.item,
           closureParameterNames(in: closure).count == 2 {
            let parameters = closureParameterNames(in: closure)
            let bindings = [
                parameters[0]: StateExpr.variable(parameters[0]),
                parameters[1]: StateExpr.variable(parameters[1])
            ]
            guard let body = decodeTypedFacadeValue(
                bodySyntax,
                scope: scope.extending(bindings: bindings.map { (sourceName: $0.key, value: $0.value) })
            ) else { return nil }
            return .foldFunction(
                FormalLambda(parameters: parameters, body: body),
                initial: initial,
                sequence: sequence
            )
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           ["selecting", "count"].contains(member.declName.baseName.sourceIdentifierName),
           let sequenceSyntax = member.base,
           let sequence = decodeTypedFacadeValue(sequenceSyntax, scope: scope),
           let closure = collectionClosure(in: call, scope: scope, argumentLabel: "where") {
            let elementScope = scope.extending(binding: closure.sourceName, to: .variable(closure.binder),
                shape: typedFacadeValueType(sequenceSyntax, scope: scope)?.selectedElement)
            guard let predicate = decodeTypedFacadeValue(closure.body, scope: elementScope) else { return nil }
            let selected = StateExpr.sequenceSelect(sequence, closure.binder, predicate)
            return member.declName.baseName.sourceIdentifierName == "count" ? .tupleLength(selected) : selected
        }
        if let type = typedFacadeType(call.calledExpression),
           type.name == "TupleExpr",
           call.arguments.isEmpty,
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty {
            return .value(.tuple([]))
        }
        if let type = typedFacadeType(call.calledExpression),
           type.name == "SetExpr" {
            return decodeTypedSetValue(
                call,
                elementType: type.terminalArgumentName(at: 0),
                scope: scope
            )
        }

        guard let access = call.calledExpression.as(MemberAccessExprSyntax.self)
        else { return nil }

        return decodeTypedMemberCall(call, access: access, scope: scope, expectedEnumType: expectedEnumType)
    }

    private func decodeTypedMemberCall(_ call: FunctionCallExprSyntax, access: MemberAccessExprSyntax,
                                       scope: TypedFacadeScope, expectedEnumType: String?) -> StateExpr? {
        // `OneOf` preserves an ordinary TLA+ union and lifts each alternative
        // as its underlying formal value.
        if ["first", "second"].contains(access.declName.baseName.sourceIdentifierName),
           let unionType = typedFacadeType(access.base),
           unionType.name == "OneOf",
           let valueSyntax = call.arguments.first?.expression,
           let value = decodeTypedFacadeValue(valueSyntax, scope: scope) {
            return value
        }

        // Preserve the explicit checked value view.
        if access.declName.baseName.sourceIdentifierName == "assuming",
           let baseSyntax = access.base,
           let base = decodeTypedFacadeValue(baseSyntax, scope: scope),
           call.arguments.count == 1,
           let metatype = call.arguments.first?.expression.as(MemberAccessExprSyntax.self),
           metatype.declName.baseName.sourceIdentifierName == "self",
           let typeSyntax = metatype.base,
           let typeName = typedFacadeType(typeSyntax)?.renderedSourceName
                ?? Self.sourceTypePath(typeSyntax)?.joined(separator: "."),
           let shape = try? sourceTypeResolver.formalShape(for: typeName), shape.isSupported {
            return .assertView(base, shape)
        }

        if access.declName.baseName.sourceIdentifierName == "literal",
           let literalType = typedFacadeType(access.base) {
            switch literalType.name {
            case "SetExpr":
                return decodeTypedSetLiteral(
                    call,
                    elementType: literalType.terminalArgumentName(at: 0),
                    scope: scope
                )
            case "TupleExpr", "ZeroBasedSequence":
                var elements: [StateExpr] = []
                for argument in call.arguments {
                    guard let element = decodeTypedFacadeValue(argument.expression, scope: scope,
                        expectedEnumType: literalType.terminalArgumentName(at: 0)) else { return nil }
                    elements.append(element)
                }
                return literalType.name == "TupleExpr" ? .tupleLiteral(elements) : formalZeroBasedSequence(elements)
            case "Pair", "Triple", "Quadruple", "Quintuple":
                let count = ["Pair": 2, "Triple": 3, "Quadruple": 4][literalType.name] ?? 5
                guard call.arguments.count == count else { return nil }
                let elements = call.arguments.compactMap { decodeTypedFacadeValue($0.expression, scope: scope) }
                guard elements.count == count else { return nil }
                let tuple = StateExpr.tupleLiteral(elements)
                if let typeName = literalType.renderedSourceName,
                   let shape = try? sourceTypeResolver.formalShape(for: typeName),
                   shape.isSupported {
                    return .assertView(tuple, shape)
                }
                return tuple
            case "Function", "PartialFunction":
                return decodeTypedFunctionLiteral(
                    call,
                    domainType: literalType.terminalArgumentName(at: 0),
                    requiresTotalDomain: literalType.name == "Function",
                    scope: scope
                )
            default:
                return nil
            }
        }

        if access.declName.baseName.sourceIdentifierName == "mapping",
           let literalType = typedFacadeType(access.base),
           ["Function", "Dictionary", "FormalDictionary"].contains(literalType.name),
           literalType.arguments.count == 2,
           let closure = call.trailingClosure,
           closureParameterNames(in: closure).count == 1,
           let parameter = closureParameterNames(in: closure).first {
            let domain: StateExpr
            if literalType.name != "Function" {
                guard call.arguments.map({ $0.label?.text }) == ["over"],
                      let syntax = call.arguments.first?.expression,
                      let decoded = decodeTypedFacadeValue(syntax, scope: scope)
                else { return nil }
                domain = decoded
            } else {
                guard let domainType = literalType.terminalArgumentName(at: 0),
                      let values = enumDefinition(named: domainType)?.finiteValues else { return nil }
                domain = .setLiteral(values.map(StateExpr.value))
            }
            let key = structuralBinderName(.expression, of: closure)
            let functionScope = scope.extending(binding: parameter,
                to: .variable(key),
                shape: literalType.argument(at: 0).flatMap { try? sourceTypeResolver.resolve($0) })
            guard let (bodySyntax, bodyScope) = scopedClosureResult(closure, scope: functionScope) else { return nil }
            let body = decodeTypedFacadeValue(
                bodySyntax,
                scope: bodyScope,
                expectedEnumType: literalType.terminalArgumentName(at: 1)
            )
                ?? decodeTypedDefaultValue(bodySyntax, expectedType: literalType.argument(at: 1))
            guard let body else { return nil }
            return .functionLiteral(
                domain,
                key,
                body
            )
        }

        if access.declName.baseName.sourceIdentifierName == "ifThenElse",
           let base = access.base,
           typedFacadeType(base)?.name == "Expr",
           let conditionSyntax = call.arguments.first?.expression,
           let thenSyntax = call.arguments.first(where: { $0.label?.text == "then" })?.expression,
           let elseSyntax = call.arguments.first(where: { $0.label?.text == "else" })?.expression,
           let condition = decodeTypedFacadeValue(conditionSyntax, scope: scope),
           let thenValue = decodeTypedFacadeValue(
                thenSyntax,
                scope: scope,
                expectedEnumType: expectedEnumType
           ),
           let elseValue = decodeTypedFacadeValue(
                elseSyntax,
                scope: scope,
                expectedEnumType: expectedEnumType
           ) {
            return .ifThenElse(condition, thenValue, elseValue)
        }

        guard let baseSyntax = access.base,
              let base = decodeTypedFacadeValue(baseSyntax, scope: scope)
        else { return nil }

        let baseType = typedFacadeValueType(baseSyntax, scope: scope)
        let elementEnumType = baseType?.selectedElement?.enumerationType
        switch access.declName.baseName.sourceIdentifierName {
        case "integerDivided", "modulo":
            let isDivision = access.declName.baseName.sourceIdentifierName == "integerDivided"
            guard call.arguments.map({ $0.label?.text }) == [isDivision ? "by" : nil],
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
                  let divisorSyntax = call.arguments.first?.expression,
                  let divisor = decodeTypedFacadeValue(divisorSyntax, scope: scope)
            else { return nil }
            return isDivision ? .integerDivide(base, divisor) : .modulo(base, divisor)
        case "contains":
            guard let memberSyntax = call.arguments.first?.expression,
                  let member = decodeTypedFacadeValue(memberSyntax, scope: scope, expectedEnumType: elementEnumType)
            else { return nil }
            if case .array = baseType {
                return formalSequenceContains(base, member)
            }
            let receiver = unparenthesized(baseSyntax)
            if receiver.is(SequenceExprSyntax.self) || receiver.is(InfixOperatorExprSyntax.self),
               case .integerRange(.value(.int(let lower)), .value(.int(let upper))) = base,
               lower <= upper, case .variable = member,
               typedFacadeValueType(unparenthesized(memberSyntax), scope: scope) == .int,
               call.arguments.count == 1, call.arguments.first?.label == nil,
               call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty {
                return (lower...upper).boundsCheck(for: member)
            }
            return .in(member, base)
        case "intersection":
            guard let otherSyntax = call.arguments.first?.expression,
                  let other = decodeTypedFacadeValue(otherSyntax, scope: scope)
            else { return nil }
            return .intersection(base, other)
        case "subtracting":
            guard let otherSyntax = call.arguments.first?.expression,
                  let other = decodeTypedFacadeValue(otherSyntax, scope: scope)
            else { return nil }
            return .setDifference(base, other)
        case "isSubset":
            guard let otherSyntax = call.arguments.first(where: { $0.label?.text == "of" })?.expression,
                  let other = decodeTypedFacadeValue(otherSyntax, scope: scope)
            else { return nil }
            return .subset(base, other)
        case "appending":
            guard let elementSyntax = call.arguments.first?.expression,
                  let element = decodeTypedFacadeValue(elementSyntax, scope: scope, expectedEnumType: elementEnumType)
            else { return nil }
            return .tupleAppend(base, element)
        case "prepending":
            guard let elementSyntax = call.arguments.first?.expression,
                  let element = decodeTypedFacadeValue(elementSyntax, scope: scope, expectedEnumType: elementEnumType)
            else { return nil }
            return .tupleConcatenate(.tupleLiteral([element]), base)
        case "concatenating":
            guard let otherSyntax = call.arguments.first?.expression,
                  let other = decodeTypedFacadeValue(otherSyntax, scope: scope)
            else { return nil }
            return .tupleConcatenate(base, other)
        case "removing" where call.arguments.first?.label?.text == "at":
            guard let indexSyntax = call.arguments.first?.expression,
                  let index = decodeTypedFacadeValue(indexSyntax, scope: scope)
            else { return nil }
            return .tupleRemoving(base, index)
        case "prefix" where call.arguments.first?.label?.text == "length":
            guard let lengthSyntax = call.arguments.first?.expression,
                  let length = decodeTypedFacadeValue(lengthSyntax, scope: scope)
            else { return nil }
            return .tuplePrefix(base, length)
        case "union", "inserting", "removing":
            guard let operand = call.arguments.first?.expression else { return nil }
            return decodeCollectionUpdate(access.declName.baseName.sourceIdentifierName, base: base,
                operand: operand, type: baseType, scope: scope)
        case "updating":
            break
        case "updatingValue", "removingValue":
            return decodeDictionaryKeyChange(access.declName.baseName.sourceIdentifierName, base: base,
                arguments: call.arguments, type: baseType, scope: scope)
        case "reduce":
            return decodeSequenceFold(call, base: base, baseType: baseType, direction: .left, scope: scope)
        case "foldRight":
            return decodeSequenceFold(call, base: base, baseType: baseType, direction: .right, scope: scope)
        case "overriding":
            guard let selectorSyntax = call.arguments.first?.expression,
                  let selection = typedSelection(of: base, type: baseType, at: selectorSyntax, scope: scope),
                  let valueSyntax = call.arguments.first(where: { $0.label?.text == "with" })?.expression,
                  let value = decodeTypedFacadeValue(valueSyntax, scope: scope, expectedEnumType: selection.type?.enumerationType)
            else { return nil }
            return .partialFunctionOverriding(base, key: selection.selector, value: value)
        case "compactMap":
            algorithmParseFailure = algorithmParseFailure ?? "compactMap reads a set into a set: write "
                + "`Set(values.compactMap { m in ... })`."
            return nil
        case "mapValues":
            guard case .dictionary(_, let element) = baseType,
                  let closure = collectionClosure(in: call, scope: scope) else { return nil }
            let key = StateExpr.variable(closure.binder)
            let inner = scope.extending(binding: closure.sourceName, to: .functionApply(base, key), shape: element)
            guard let value = decodeTypedFacadeValue(closure.body, scope: inner) else { return nil }
            return .functionLiteral(.domain(base), closure.binder, value)
        case "filter", "filtering", "map", "mapping", "flatMapping":
            guard let closure = collectionClosure(in: call, scope: scope) else {
                algorithmParseFailure = algorithmParseFailure
                    ?? "\(access.declName.baseName.sourceIdentifierName) requires one typed closure."
                return nil
            }
            guard let expression = decodeTypedFacadeValue(
                closure.body,
                scope: scope.extending(binding: closure.sourceName, to: .variable(closure.binder),
                    shape: typedFacadeValueType(baseSyntax, scope: scope)?.selectedElement)
            ) else {
                algorithmParseFailure = algorithmParseFailure
                    ?? "\(access.declName.baseName.sourceIdentifierName) could not decode its body."
                return nil
            }
            switch access.declName.baseName.sourceIdentifierName {
            case "filter":
                if case .array = baseType { return .sequenceSelect(base, closure.binder, expression) }
                return .setFilter(base, closure.binder, expression)
            case "map":
                if case .array = baseType {
                    return formalSequenceTraversal(.map, base, parameter: closure.binder, body: expression)
                }
                guard decodesHelperBody, let range = Self.integerRangeParts(unparenthesized(baseSyntax)) else { return nil }
                return decodeRangeMap(range, scope: scope, parameter: closure.binder, body: expression)
            case "filtering": return .setFilter(base, closure.binder, expression)
            case "flatMapping": return .unionAll(.setMap(expression, closure.binder, base))
            default: return .setMap(expression, closure.binder, base)
            }
        case "at":
            guard let indexSyntax = call.arguments.first?.expression,
                  let index = decodeTypedFacadeValue(indexSyntax, scope: scope)
            else { return nil }
            if case .value(.int(let position)) = index {
                return .tupleAccess(base, position)
            }
            return .tupleDynamicAccess(base, index)
        default:
            return nil
        }

        guard let selectorSyntax = call.arguments.first?.expression,
              let selection = typedSelection(of: base, type: baseType, at: selectorSyntax, scope: scope)
        else { return nil }

        if let closure = call.trailingClosure {
            guard closure.statements.count == 1,
                  case .expr(let body) = closure.statements.first?.item,
                  let parameter = closureParameterNames(in: closure).first,
                  closureParameterNames(in: closure).count == 1
            else { return nil }
            guard let value = decodeTypedFacadeValue(
                    body,
                    scope: scope.extending(binding: parameter, to: selection.value, shape: selection.type),
                    expectedEnumType: selection.type?.enumerationType
                  )
            else { return nil }
            return .except(base, selection.selector, value)
        }

        guard let valueSyntax = call.arguments.first(where: { $0.label?.text == "to" })?.expression,
              let value = decodeTypedFacadeValue(valueSyntax, scope: scope, expectedEnumType: selection.type?.enumerationType)
        else { return nil }
        return .except(base, selection.selector, value)
    }

    func decodeCollectionUpdate(_ name: String, base: StateExpr, operand: ExprSyntax,
                             type: CompiledValueType?, scope: TypedFacadeScope) -> StateExpr? {
        guard let value = decodeTypedFacadeValue(operand, scope: scope,
            expectedType: name == "union" ? type : type?.selectedElement) else { return nil }
        switch name {
        case "appending": return .tupleAppend(base, value)
        case "union": return .union(base, value)
        case "inserting": return .union(base, .setLiteral([value]))
        case "removing": return .setDifference(base, .setLiteral([value]))
        default: return nil
        }
    }

    /// `updatingValue(_:forKey:)` adds or replaces one key of a dictionary; `removingValue(forKey:)` removes one.
    func decodeDictionaryKeyChange(_ name: String, base: StateExpr, arguments: LabeledExprListSyntax,
                                   type: CompiledValueType?, scope: TypedFacadeScope) -> StateExpr? {
        var keyType: CompiledValueType?, valueType: CompiledValueType?
        if case .dictionary(let key, let value) = type { (keyType, valueType) = (key, value) }
        guard let keySyntax = arguments.last, keySyntax.label?.text == "forKey",
              let key = decodeTypedFacadeValue(keySyntax.expression, scope: scope, expectedType: keyType)
        else { return nil }
        switch (name, arguments.count) {
        case ("removingValue", 1): return .functionRemovingKey(base, key: key)
        case ("updatingValue", 2):
            guard let valueSyntax = arguments.first, valueSyntax.label == nil,
                  let value = decodeTypedFacadeValue(valueSyntax.expression, scope: scope, expectedType: valueType)
            else { return nil }
            return .partialFunctionOverriding(base, key: key, value: value)
        default: return nil
        }
    }

    func decodeTypedFacadeValue(
        _ expression: ExprSyntax,
        scope: TypedFacadeScope,
        expectedEnumType: String? = nil,
        expectedType: CompiledValueType? = nil,
        requiresFormalResult: Bool = false
    ) -> StateExpr? {
        if let call = expression.as(FunctionCallExprSyntax.self),
           let reference = call.calledExpression.as(DeclReferenceExprSyntax.self) {
            if let operation = scope.recursiveOperator(for: reference) {
                guard call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty, call.arguments.count == 1,
                      let argument = call.arguments.first, argument.label == nil,
                      let value = decodeTypedFacadeValue(argument.expression, scope: scope) else { return nil }
                return .recursiveCall(operation, [value])
            }
            if scope.operatorParameter(for: reference) != nil { return decodeHelperFunctionCall(call, scope: scope) }
        }
        if let input = configurationParameter(expression, in: scope) { return .parameter(input.reference) }
        if let field = authoredField(expression, scope: scope) { return .variable(field.0) }
        if let cases = allCases(expression) { return cases }
        if let constant = staticConstant(expression) { return decodeTypedFacadeValue(constant, scope: scope) }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let collection = collectionDomain(call, scope: scope) { return collection.value }
        if let chosen = chosenMember(expression) {
            guard case .exists(let domain, let binder, let predicate)? = decodeQuantifier(chosen.contains, scope: scope) else {
                return nil
            }
            return .choose(domain, binder, predicate)
        }
        let expectedType = expectedType ?? expectedEnumType.flatMap { try? sourceTypeResolver.resolve($0) }
        let expectedEnumType = expectedType?.enumerationType ?? expectedEnumType
        if let observation = effectObservation(expression, scope: scope) { return observation }
        if decodesHelperBody, let payload = decodeOneOfPayload(expression, scope: scope) { return payload }
        if let variant = decodeVariantExpression(expression, scope: scope, expectedType: expectedType) { return variant }
        if let decided = decodeTypedFacadeValueSection1(expression, scope: scope, expectedEnumType: expectedEnumType,
            expectedType: expectedType, requiresFormalResult: requiresFormalResult) { return decided }
        if let decided = decodeTypedFacadeValueSection2(expression, scope: scope, expectedEnumType: expectedEnumType,
            expectedType: expectedType, requiresFormalResult: requiresFormalResult) { return decided }
        if let decided = decodeTypedFacadeValueSection3(expression, scope: scope, expectedEnumType: expectedEnumType,
            expectedType: expectedType, requiresFormalResult: requiresFormalResult) { return decided }
        if let decided = decodeTypedFacadeValueSection4(expression, scope: scope, expectedEnumType: expectedEnumType,
            expectedType: expectedType, requiresFormalResult: requiresFormalResult) { return decided }
        return decodeTypedFacadeValueSection5(expression, scope: scope, expectedEnumType: expectedEnumType,
            expectedType: expectedType, requiresFormalResult: requiresFormalResult)
    }

    /// Section 1 of `decodeTypedFacadeValue`: nil tries the next section; a value, possibly `.some(nil)`, decides.
    /// Each section's locals live in its own frame, so the frames the decoder's recursion stacks stay small.
    /// `Self.ballots` (or `Model.ballots`) in a struct model: the model's `static let` constant, bound by its bare name.
    func staticConstant(_ expression: ExprSyntax) -> ExprSyntax? {
        guard authoredState.namesFieldsBare, let member = expression.as(MemberAccessExprSyntax.self),
              let base = member.base?.as(DeclReferenceExprSyntax.self),
              base.baseName.tokenKind == .keyword(.Self) || base.baseName.text == sourceModelTypeName,
              member.declName.argumentNames == nil else { return nil }
        return ExprSyntax(DeclReferenceExprSyntax(baseName: member.declName.baseName.trimmed))
    }

    /// Swift collection domains share the operand conversion used by `oneOf`. A Swift array supplies
    /// its set of elements, while a range or set is already a domain.
    private func collectionDomain(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope)
        -> (value: StateExpr, type: CompiledValueType)? {
        guard decodesHelperBody, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              ["all", "allSorted"].contains(member.declName.baseName.text),
              let base = member.base,
              let path = Self.sourceTypePath(base.as(GenericSpecializationExprSyntax.self)?.expression ?? base),
              let name = path.last, path == [name] || path == ["Swift", name],
              collectionOwnerIsUnbound(path, scope: scope),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let first = call.arguments.first, let input = choiceDomain(first.expression, scope: scope) else { return nil }
        let operation = member.declName.baseName.text
        let labels = call.arguments.map { $0.label?.text }
        switch (name, operation) {
        case ("Set", "all") where labels == ["subsetsOf"]:
            return (.powerSet(input.domain), .set(.set(input.element)))
        case ("Array", "all") where labels == ["of"]:
            return (.sequenceSet(input.domain), .set(.array(input.element)))
        case ("Array", "all"), ("Array", "allSorted"):
            guard labels == ["of", "counts"] else { return nil }
            guard let last = call.arguments.last, let counts = choiceDomain(last.expression, scope: scope),
                  counts.element == .int else { return nil }
            let domain = formalSequenceDomain(elements: input.domain, lengths: counts.domain,
                kind: operation == "allSorted" ? .sorted : .sequences)
            return (domain, .set(.array(input.element)))
        case ("Dictionary", "all") where labels == ["from", "to"]:
            guard let last = call.arguments.last, let values = choiceDomain(last.expression, scope: scope) else { return nil }
            return (.functionSet(input.domain, values.domain), .set(.dictionary(input.element, values.element)))
        default: return nil
        }
    }

    /// `xs.first(where: p)!` or `xs.first { p }!` over a set in plain Swift: some member that passes, TLA+'s CHOOSE.
    /// Returned as the receiver and the same test spelled `xs.contains { p }`, which the quantifier decoder reads.
    func chosenMember(_ expression: ExprSyntax) -> (receiver: ExprSyntax, contains: ExprSyntax)? {
        if let chosen = chooseCall(expression) { return chosen }
        guard decodesHelperBody, let unwrap = expression.as(ForceUnwrapExprSyntax.self),
              let call = unwrap.expression.as(FunctionCallExprSyntax.self),
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "first", let receiver = member.base else { return nil }
        let closure: ClosureExprSyntax
        if let trailing = call.trailingClosure, call.arguments.isEmpty {
            closure = trailing
        } else if call.trailingClosure == nil, call.arguments.count == 1, call.arguments.first?.label?.text == "where",
                  let written = call.arguments.first?.expression.as(ClosureExprSyntax.self) {
            closure = written
        } else {
            return nil
        }
        let contains = FunctionCallExprSyntax(
            calledExpression: ExprSyntax(member.with(\.declName, DeclReferenceExprSyntax(baseName: .identifier("contains")))),
            leftParen: nil, arguments: [], rightParen: nil, trailingClosure: closure)
        return (receiver, ExprSyntax(contains))
    }

    /// `choose(from: xs) { p }` or `choose(from: xs, where: p)`: the library's CHOOSE, which picks the same member in every run.
    private func chooseCall(_ expression: ExprSyntax) -> (receiver: ExprSyntax, contains: ExprSyntax)? {
        guard decodesHelperBody, let call = expression.as(FunctionCallExprSyntax.self),
              let name = call.calledExpression.as(DeclReferenceExprSyntax.self), name.baseName.text == "choose",
              let first = call.arguments.first, first.label?.text == "from" else { return nil }
        let closure: ClosureExprSyntax
        if let trailing = call.trailingClosure, call.arguments.count == 1 {
            closure = trailing
        } else if call.trailingClosure == nil, call.arguments.count == 2, call.arguments.last?.label?.text == "where",
                  let written = call.arguments.last?.expression.as(ClosureExprSyntax.self) {
            closure = written
        } else {
            return nil
        }
        let receiver = first.expression.trimmed
        let contains = FunctionCallExprSyntax(
            calledExpression: ExprSyntax(MemberAccessExprSyntax(base: receiver, name: .identifier("contains"))),
            leftParen: nil, arguments: [], rightParen: nil, trailingClosure: closure.with(\.leadingTrivia, .space))
        return (receiver, ExprSyntax(contains))
    }

    /// `T.allCases` of a finite enum in plain Swift: its cases in declaration order, as Swift's array is.
    private func allCases(_ expression: ExprSyntax) -> StateExpr? {
        guard decodesHelperBody, let member = expression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.sourceIdentifierName == "allCases",
              let type = terminalTypeName(in: member.base),
              let definition = enumDefinition(named: type), definition.isFiniteDomain else { return nil }
        return .tupleLiteral(definition.finiteValues.map(StateExpr.value))
    }

    private func decodeTypedFacadeValueSection1(
        _ expression: ExprSyntax, scope: TypedFacadeScope, expectedEnumType: String?,
        expectedType: CompiledValueType?, requiresFormalResult: Bool
    ) -> StateExpr?? {
        if let optional = expectedEnumType, optional.hasSuffix("?") {
            if expression.is(NilLiteralExprSyntax.self) { return .value(.string("none")) }
            let wrapped = String(optional.dropLast())
            if typedFacadeValueType(expression, scope: scope) == .named(wrapped),
               let declaration = enumDefinition(named: wrapped),
               let value = decodeTypedFacadeValue(expression, scope: scope, expectedEnumType: wrapped) {
                return .assertView(value, .finite(typeName: wrapped, values: declaration.cases.map(\.value)))
            }
        }
        if let tuple = expression.as(TupleExprSyntax.self), tuple.elements.count == 1,
           let element = tuple.elements.first, element.label == nil {
            return decodeTypedFacadeValue(element.expression, scope: scope,
                expectedEnumType: expectedEnumType, expectedType: expectedType,
                requiresFormalResult: requiresFormalResult)
        }
        if !requiresFormalResult, isSwiftIntegerSyntax(expression, scope: scope),
           case .int(let integer)? = decodeSwiftScalarValue(expression, scope: scope) {
            return .value(.int(integer))
        }
        if let integer = decodeSwiftIntegerBound(expression, scope: scope) {
            return .value(.int(integer))
        }
        return .none
    }

    /// Section 2 of `decodeTypedFacadeValue`: nil tries the next section; a value, possibly `.some(nil)`, decides.
    /// Each section's locals live in its own frame, so the frames the decoder's recursion stacks stay small.
    private func decodeTypedFacadeValueSection2(
        _ expression: ExprSyntax, scope: TypedFacadeScope, expectedEnumType: String?,
        expectedType: CompiledValueType?, requiresFormalResult: Bool
    ) -> StateExpr?? {
        if case .oneOf(let first, let second) = expectedType,
           let call = expression.as(FunctionCallExprSyntax.self),
           let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.base == nil,
           call.arguments.count == 1, call.arguments.first?.label == nil,
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
           let argument = call.arguments.first?.expression {
            switch member.declName.baseName.sourceIdentifierName {
            case "first": return decodeTypedFacadeValue(argument, scope: scope, expectedType: first)
            case "second": return decodeTypedFacadeValue(argument, scope: scope, expectedType: second)
            default: break
            }
        }
        if let checking = decodeCheckingExpression(expression, scope: scope) { return checking }
        if let enabled = decodeStepEnabledness(expression, scope: scope) { return enabled }
        if let array = expression.as(ArrayExprSyntax.self) {
            // Plain Swift: `[Outcome.prepared, .aborted]` takes its element type from the first element, as Swift does.
            let element = expectedType?.selectedElement
                ?? (decodesHelperBody ? typedFacadeValueType(expression, scope: scope)?.selectedElement : nil)
            let elementEnum = expectedEnumType ?? element?.enumerationType
            let elements = array.elements.compactMap {
                decodeTypedFacadeValue($0.expression, scope: scope,
                    expectedEnumType: elementEnum, expectedType: element)
            }
            guard elements.count == array.elements.count else { return .some(nil) }
            if case .set = expectedType {
                var seen: Set<StateExpr> = []
                return .setLiteral(elements.filter { seen.insert($0).inserted })
            }
            let literals = elements.compactMap { value -> TLAValue? in
                if case .value(let literal) = value { return literal }
                return nil
            }
            return literals.count == elements.count ? .value(.tuple(literals)) : .tupleLiteral(elements)
        }
        return .none
    }

    /// Section 3 of `decodeTypedFacadeValue`: nil tries the next section; a value, possibly `.some(nil)`, decides.
    /// Each section's locals live in its own frame, so the frames the decoder's recursion stacks stay small.
    private func decodeTypedFacadeValueSection3(
        _ expression: ExprSyntax, scope: TypedFacadeScope, expectedEnumType: String?,
        expectedType: CompiledValueType?, requiresFormalResult: Bool
    ) -> StateExpr?? {
        if let dictionary = expression.as(DictionaryExprSyntax.self) {
            return decodeDictionaryLiteral(dictionary, scope: scope, expectedType: expectedType)
        }
        if decodesHelperBody, let call = expression.as(FunctionCallExprSyntax.self),
           let mapping = decodeHelperCollectionMapping(call, scope: scope) {
            return mapping
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           call.calledExpression.is(GenericSpecializationExprSyntax.self),
           isCollectionConstructor(call, named: "Dictionary", scope: scope) {
            guard call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return .some(nil) }
            if call.arguments.isEmpty { return .value(.function([:])) }
            guard call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
                  let dictionary = argument.expression.as(DictionaryExprSyntax.self) else { return .some(nil) }
            return decodeDictionaryLiteral(dictionary, scope: scope,
                expectedType: typedFacadeValueType(expression, scope: scope))
        }
        if let call = expression.as(FunctionCallExprSyntax.self), nominalStructType(call.calledExpression) != nil {
            return decodeNominalRecord(call, scope: scope)
        }
        if let call = expression.as(FunctionCallExprSyntax.self), let record = decodeGenericHelperRecord(call, scope: scope) {
            return record
        }
        if let call = expression.as(FunctionCallExprSyntax.self), isCollectionConstructor(call, named: "Array", scope: scope) {
            guard call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return .some(nil) }
            if call.arguments.isEmpty { return .tupleLiteral([]) }
            if decodesHelperBody, call.arguments.map({ $0.label?.text }) == ["repeating", "count"],
               let first = call.arguments.first, let last = call.arguments.last,
               let value = decodeTypedFacadeValue(first.expression, scope: scope),
               let count = decodeTypedFacadeValue(last.expression, scope: scope) {
                // Swift evaluates the element once, even when the result is empty.
                let element = structuralBinderName(.expression, of: first)
                let index = structuralBinderName(.expression, of: last)
                return .letValue(element, value, .sequenceFromFunction(
                    .functionLiteral(.integerRange(.int(1), count), index, .variable(element))))
            }
            if call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
               let shortened = decodeShortenedArray(argument.expression, scope: scope) {
                return shortened
            }
            guard call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
                  argument.expression.is(ArrayExprSyntax.self) else { return .some(nil) }
            let element = typedFacadeValueType(expression, scope: scope)?.selectedElement
            return decodeTypedFacadeValue(argument.expression, scope: scope,
                expectedType: element.map(CompiledValueType.array))
        }
        if let call = expression.as(FunctionCallExprSyntax.self), isCollectionConstructor(call, named: "Set", scope: scope) {
            guard call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return .some(nil) }
            if call.arguments.isEmpty {
                if case .set(let element) = typedFacadeValueType(expression, scope: scope), element.resolved {
                    return .typedEmptySet(.init(element))
                }
                return .setLiteral([])
            }
            guard call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil else {
                return .some(nil)
            }
            guard let array = argument.expression.as(ArrayExprSyntax.self) else {
                if decodesHelperBody, [["Set"], ["Swift", "Set"]].contains(Self.sourceTypePath(call.calledExpression)),
                   case .set = typedFacadeValueType(argument.expression, scope: scope) {
                    // `Set(dict.keys)`, `Set(dict.values)`: already a set.
                    return decodeTypedFacadeValue(argument.expression, scope: scope)
                }
                guard decodesHelperBody, [["Set"], ["Swift", "Set"]].contains(Self.sourceTypePath(call.calledExpression)),
                      case .array = typedFacadeValueType(argument.expression, scope: scope),
                      let sequence = decodeTypedFacadeValue(argument.expression, scope: scope) else { return .some(nil) }
                let index = structuralBinderName(.expression, of: call)
                return .setMap(.tupleDynamicAccess(sequence, .variable(index)), index, .domain(sequence))
            }
            let elementType = typedFacadeValueType(expression, scope: scope)?.selectedElement
            let elements = array.elements.compactMap {
                decodeTypedFacadeValue($0.expression, scope: scope, expectedType: elementType)
            }
            guard elements.count == array.elements.count else { return .some(nil) }
            var seen: Set<StateExpr> = []
            return .setLiteral(elements.filter { seen.insert($0).inserted })
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           compilerGrammarName(in: call.calledExpression) == (authoredState.namesFieldsBare ? "sum" : "Sum"),
           call.arguments.count == 2,
           call.arguments.first?.label == nil,
           call.arguments.last?.label?.text == "over",
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
           let functionSyntax = call.arguments.first?.expression,
           let domainSyntax = call.arguments.last?.expression,
           let function = decodeTypedFacadeValue(functionSyntax, scope: scope),
           let domain = decodeTypedFacadeValue(domainSyntax, scope: scope) {
            requiresFunctionsModule = true
            return .setSum(function, domain)
        }
        return .none
    }

    /// Section 4 of `decodeTypedFacadeValue`: nil tries the next section; a value, possibly `.some(nil)`, decides.
    /// Each section's locals live in its own frame, so the frames the decoder's recursion stacks stay small.
    private func decodeTypedFacadeValueSection4(
        _ expression: ExprSyntax, scope: TypedFacadeScope, expectedEnumType: String?,
        expectedType: CompiledValueType?, requiresFormalResult: Bool
    ) -> StateExpr?? {
        let formalMember = expression.as(MemberAccessExprSyntax.self)
            ?? expression.as(FunctionCallExprSyntax.self)?.calledExpression.as(MemberAccessExprSyntax.self)
        if terminalTypeName(in: formalMember?.base) == "StateExpr" {
            let outerSourceScope = sourceScope
            sourceScope = sourceScope.merging(scope)
            defer { sourceScope = outerSourceScope }
            if formalMember?.declName.baseName.sourceIdentifierName == "operatorApplication" {
                return decodeTypedFacadeExpr(expression, scope: sourceScope, expectedEnumType: expectedEnumType)
            }
            return decodeStateExpr(expression)
        }
        if let domain = finiteAlgorithmDomain(expression) {
            return .value(.set(Set(domain.values)))
        }
        if let integer = SourceIntegerLiteral.value(expression) { return .value(.int(integer)) }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let constructor = compilerGrammarName(in: call.calledExpression),
           constructor == "FormalModuleParameter" || constructor == "Parameter",
           let name = call.arguments.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
            return .variable(name)
        }
        if let filledSequence = decodeZeroBasedSequenceFill(expression, scope: scope) {
            return filledSequence
        }
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            let name = reference.baseName.sourceIdentifierName
            if let value = scope.value(for: reference) { return value }
            if let constant = constants.value(named: name) { return .value(constant) }
            if let state = sourceScope.value(for: reference) { return state }
            // Formal expressions may defer names to binding. Algorithm syntax
            // must resolve Swift values in the visible lexical scope.
            guard allowsUnboundValueNames, scope.recursiveOperator(for: reference) == nil else { return .some(nil) }
            return .variable(name)
        }

        return .none
    }

    /// The last section of `decodeTypedFacadeValue`: it always decides.
    private func decodeTypedFacadeValueSection5(
        _ expression: ExprSyntax, scope: TypedFacadeScope, expectedEnumType: String?,
        expectedType: CompiledValueType?, requiresFormalResult: Bool
    ) -> StateExpr? {
        if let literal = expression.as(BooleanLiteralExprSyntax.self) {
            return .value(.bool(literal.literal.text == "true"))
        }
        if let literal = expression.as(StringLiteralExprSyntax.self),
           let value = literal.representedLiteralValue {
            return .value(.canonicalSwiftString(value))
        }
        if let enumCase = decodeEnumCase(expression, expectedType: expectedEnumType) {
            return enumCase
        }
        if let member = expression.as(MemberAccessExprSyntax.self),
           let type = terminalTypeName(in: member.base),
           enumDefinition(named: type) != nil {
            return nil
        }
        if let decoded = decodeTypedFacadeExpr(
            expression,
            scope: scope,
            expectedEnumType: expectedEnumType
        ) {
            return decoded
        }
        guard allowsUnboundValueNames, scope.isEmpty,
              expectedEnumType.flatMap({ enumDefinition(named: $0) }) == nil
        else { return nil }
        return decodeStateExpr(expression)
    }

    private func decodeSwiftIntegerBound(_ syntax: ExprSyntax, scope: TypedFacadeScope) -> Int? {
        guard let member = syntax.as(MemberAccessExprSyntax.self), let base = member.base,
              ["min", "max"].contains(member.declName.baseName.sourceIdentifierName),
              let path = Self.sourceTypePath(base), let root = path.first,
              path.count == 1 || path == ["Swift", "Int"],
              !scope.containsBinding(named: root), !sourceScope.containsBinding(named: root),
              constants.value(named: root) == nil,
              sourceTypes.aliases["Swift"] == nil, sourceTypes.structs["Swift"] == nil,
              !sourceTypes.enums.contains(where: { $0.typeName == "Swift" }),
              (try? sourceTypeResolver.resolve(path.joined(separator: "."))) == .int else { return nil }
        // shortcut: external type/module binding still needs Swift binding evidence.
        return member.declName.baseName.sourceIdentifierName == "min" ? Int.min : Int.max
    }

    func requiresFormalIntegerResult(_ annotation: TypeAnnotationSyntax?) -> Bool {
        guard var type = annotation?.type else { return false }
        var visited: Set<String> = []
        while let reference = type.as(IdentifierTypeSyntax.self),
              reference.genericArgumentClause == nil,
              let alias = sourceTypes.aliases[reference.name.sourceIdentifierName] {
            guard visited.insert(reference.name.sourceIdentifierName).inserted else { return true }
            type = alias
        }
        // shortcut: unknown explicit result types keep formal decoding; widen with Swift binding evidence.
        return Self.terminalTypeName(type) != "Int"
    }

    private func isSwiftIntegerSyntax(_ syntax: ExprSyntax, scope: TypedFacadeScope = .empty) -> Bool {
        if syntax.is(IntegerLiteralExprSyntax.self) || decodeSwiftIntegerBound(syntax, scope: scope) != nil {
            return true
        }
        if let group = syntax.as(TupleExprSyntax.self), group.elements.count == 1,
           let element = group.elements.first, element.label == nil {
            return isSwiftIntegerSyntax(element.expression, scope: scope)
        }
        if let prefix = syntax.as(PrefixOperatorExprSyntax.self), ["+", "-"].contains(prefix.operator.text) {
            return isSwiftIntegerSyntax(prefix.expression, scope: scope)
        }
        let elements: [ExprSyntax]
        if let infix = syntax.as(InfixOperatorExprSyntax.self) {
            elements = [infix.leftOperand, infix.operator, infix.rightOperand]
        } else if let sequence = syntax.as(SequenceExprSyntax.self) {
            elements = Array(sequence.elements)
        } else { return false }
        return !elements.isEmpty && elements.count % 2 == 1
            && stride(from: 0, to: elements.count, by: 2).allSatisfy {
                isSwiftIntegerSyntax(elements[$0], scope: scope)
            }
            && stride(from: 1, to: elements.count, by: 2).allSatisfy {
                elements[$0].as(BinaryOperatorExprSyntax.self).map {
                    ["+", "-", "*", "/", "%"].contains($0.operator.text)
                } == true
            }
    }

    func decodeSwiftScalarValue(_ syntax: ExprSyntax, scope: TypedFacadeScope = .empty) -> TLAValue? {
        let supported = isSwiftIntegerSyntax(syntax, scope: scope)
            || syntax.tokens(viewMode: .sourceAccurate).allSatisfy { token in
            if case .integerLiteral = token.tokenKind { return true }
            if case .identifier = token.tokenKind {
                let reference = DeclReferenceExprSyntax(baseName: token)
                guard let shape = scope.shape(for: reference),
                      case .value(let literal)? = scope.value(for: reference) else { return false }
                switch (shape, literal) {
                case (.int, .int), (.bool, .bool): return true
                default: return false
                }
            }
            return ["(", ")", "+", "-", "*", "/", "%", "true", "false", "!", "&&", "||",
                    "==", "!=", "<", "<=", ">", ">="].contains(token.text)
        }
        guard SourceIntegerLiteral.value(syntax) == nil, supported else { return nil }
        let decoded = decodeTypedFacadeExpr(syntax, scope: scope)
            ?? decodeTypedFacadeValue(syntax, scope: scope, requiresFormalResult: true)
        guard let expression = decoded else { return nil }
        func value(_ expression: StateExpr) -> TLAValue? {
            switch expression {
            case .value(.int(let integer)): return .int(integer)
            case .value(.bool(let boolean)): return .bool(boolean)
            case .negate(let operand):
                guard case .int(let operand)? = value(operand) else { return nil }
                let result = 0.subtractingReportingOverflow(operand)
                return result.overflow ? nil : .int(result.partialValue)
            case .add(let left, let right), .subtract(let left, let right),
                 .multiply(let left, let right), .swiftQuotient(let left, let right),
                 .swiftRemainder(let left, let right):
                guard case .int(let left)? = value(left), case .int(let right)? = value(right) else { return nil }
                let result: (partialValue: Int, overflow: Bool)
                switch expression {
                case .add: result = left.addingReportingOverflow(right)
                case .subtract: result = left.subtractingReportingOverflow(right)
                case .multiply: result = left.multipliedReportingOverflow(by: right)
                case .swiftQuotient:
                    return (try? _NativeMachineOperations.swiftQuotient(left, right)).map(TLAValue.int)
                case .swiftRemainder:
                    return (try? _NativeMachineOperations.swiftRemainder(left, right)).map(TLAValue.int)
                default: return nil
                }
                return result.overflow ? nil : .int(result.partialValue)
            case .not(let operand):
                guard case .bool(let operand)? = value(operand) else { return nil }
                return .bool(!operand)
            case .and(let left, let right):
                guard case .bool(let left)? = value(left) else { return nil }
                guard left else { return .bool(false) }
                guard case .bool(let right)? = value(right) else { return nil }
                return .bool(right)
            case .or(let left, let right):
                guard case .bool(let left)? = value(left) else { return nil }
                if left { return .bool(true) }
                guard case .bool(let right)? = value(right) else { return nil }
                return .bool(right)
            case .equal(let left, let right), .notEqual(let left, let right):
                guard let left = value(left), let right = value(right) else { return nil }
                switch (left, right) {
                case (.int, .int), (.bool, .bool):
                    let equal = left == right
                    if case .notEqual = expression { return .bool(!equal) }
                    return .bool(equal)
                default: return nil
                }
            case .lessThan(let left, let right), .lessOrEqual(let left, let right),
                 .greaterThan(let left, let right), .greaterOrEqual(let left, let right):
                guard case .int(let left)? = value(left), case .int(let right)? = value(right) else { return nil }
                switch expression {
                case .lessThan: return .bool(left < right)
                case .lessOrEqual: return .bool(left <= right)
                case .greaterThan: return .bool(left > right)
                case .greaterOrEqual: return .bool(left >= right)
                default: return nil
                }
            default: return nil
            }
        }
        return value(expression)
    }

    private func decodeDictionaryLiteral(
        _ dictionary: DictionaryExprSyntax, scope: TypedFacadeScope, expectedType: CompiledValueType?
    ) -> StateExpr? {
        guard case .elements(let entries) = dictionary.content else { return .value(.function([:])) }
        let keyType: CompiledValueType?
        let valueType: CompiledValueType?
        if case .dictionary(let key, let value) = expectedType {
            keyType = key
            valueType = value
        } else {
            keyType = nil
            valueType = nil
        }
        var keys: [StateExpr] = []
        var values: [StateExpr] = []
        var seen: Set<StateExpr> = []
        for entry in entries {
            guard let key = decodeTypedFacadeValue(entry.key, scope: scope, expectedType: keyType),
                  let value = decodeTypedFacadeValue(entry.value, scope: scope, expectedType: valueType),
                  seen.insert(key).inserted else { return nil }
            keys.append(key)
            values.append(value)
        }
        guard !keys.isEmpty else { return .value(.function([:])) }
        let prefix = structuralBinderName(.expression, of: dictionary)
        if keys.count == 1 {
            let binder = StateExpr.freshBoundName("\(prefix)_selected", avoiding: values[0].freeVariableNames)
            return .functionLiteral(.setLiteral(keys), binder, values[0])
        }
        let keyNames = keys.indices.map { "\(prefix)_key\($0)" }
        let valueNames = values.indices.map { "\(prefix)_value\($0)" }
        let selected = "\(prefix)_selected"
        let domain = StateExpr.setLiteral(keyNames.map(StateExpr.variable))
        let branches = zip(keyNames, valueNames).flatMap { key, value in
            [StateExpr.equal(.variable(selected), .variable(key)), .variable(value)]
        }
        let function = StateExpr.functionLiteral(domain, selected, .caseExpr(branches, nil))
        var result = StateExpr.caseExpr([
            .equal(.cardinality(domain), .int(keys.count)), function
        ], nil)
        for index in keys.indices.reversed() {
            result = .letValue(keyNames[index], keys[index],
                .letValue(valueNames[index], values[index], result))
        }
        return result
    }

    private func decodeStepEnabledness(_ expression: ExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        let call = expression.as(FunctionCallExprSyntax.self)
        if !structActions.isEmpty, let call, let reference = call.calledExpression.as(DeclReferenceExprSyntax.self),
           reference.baseName.sourceIdentifierName == "isEnabled", !scope.containsBinding(named: "isEnabled") {
            return decodeStructEnabledness(call, scope: scope)
        }
        guard let member = (call?.calledExpression ?? expression).as(MemberAccessExprSyntax.self),
              let reference = member.base?.as(DeclReferenceExprSyntax.self),
              scope.value(for: reference) == nil,
              let step = specBindings.atomicSteps[reference.baseName.sourceIdentifierName] else { return nil }
        let name = member.declName.baseName.sourceIdentifierName
        guard let call else { return name == "enabled" ? step.enabled.stateExpr : nil }
        guard name == "isEnabled", call.arguments.count == 1, let arg = call.arguments.first,
              arg.label?.text == "for", call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let value = decodeTypedFacadeValue(arg.expression, scope: scope) else { return nil }
        return .enabledAction(step.model.label.name, argument: value)
    }

    private func decodeEnumCase(
        _ expression: ExprSyntax,
        expectedType: String? = nil
    ) -> StateExpr? {
        guard let member = expression.as(MemberAccessExprSyntax.self) else { return nil }
        if member.base != nil {
            guard let type = terminalTypeName(in: member.base),
                  let declaration = member.base.flatMap({ enumDefinition(named: $0.trimmedDescription) }) ?? enumDefinition(named: type),
                  let value = declaration.value(named: member.declName.baseName.sourceIdentifierName)
            else { return nil }
            return .value(value)
        }
        if let expectedType, expectedType.hasSuffix("?") {
            if member.declName.baseName.sourceIdentifierName == "none" { return .value(.string("none")) }
            return enumDefinition(named: String(expectedType.dropLast()))?
                .value(named: member.declName.baseName.sourceIdentifierName).map(StateExpr.value)
        }
        if let expectedType, let declaration = enumDefinition(named: expectedType) {
            return declaration.value(named: member.declName.baseName.sourceIdentifierName).map(StateExpr.value)
        }
        let matches = sourceTypes.enums.compactMap {
            $0.value(named: member.declName.baseName.sourceIdentifierName)
        }
        if matches.count == 1, let value = matches.first {
            return .value(value)
        }
        if matches.count > 1 {
            algorithmParseFailure = "Enum case '.\(member.declName.baseName.sourceIdentifierName)' is ambiguous in this scope."
        }
        return nil
    }

    func typedSelection(
        of base: StateExpr,
        type: CompiledValueType?,
        at expression: ExprSyntax,
        scope: TypedFacadeScope
    ) -> (selector: StateExpr, value: StateExpr, type: CompiledValueType?)? {
        let keyType: CompiledValueType?
        if case .dictionary(let key, _) = type { keyType = key } else { keyType = nil }
        guard let index = decodeTypedFacadeValue(
            expression, scope: scope, expectedEnumType: keyType?.enumerationType
        ) else { return nil }
        guard case .array = type else { return (index, .functionApply(base, index), type?.selectedElement) }
        // A helper's body is Swift: its arrays count from 0, the formal sequence from 1.
        let position: StateExpr
        if !decodesHelperBody {
            position = index
        } else if case .value(.int(let offset)) = index, offset < Int.max {
            position = .value(.int(offset + 1))
        } else {
            position = .add(index, .value(.int(1)))
        }
        return (position, .tupleDynamicAccess(base, position), type?.selectedElement)
    }

    /// A record field may be qualified by its enclosing model type, while an
    /// enum case must remain a formal enum value. Reduce either spelling to
    /// its terminal type name before consulting the enum namespace.
    func terminalTypeName(in expression: ExprSyntax?) -> String? {
        if let generic = expression?.as(GenericSpecializationExprSyntax.self) {
            return terminalTypeName(in: generic.expression)
        }
        if let reference = expression?.as(DeclReferenceExprSyntax.self) {
            return reference.baseName.sourceIdentifierName
        }
        if let member = expression?.as(MemberAccessExprSyntax.self) {
            return member.declName.baseName.sourceIdentifierName
        }
        return nil
    }

    package func compilerGrammarName(in expression: ExprSyntax?) -> String? {
        let base = expression?.as(GenericSpecializationExprSyntax.self)?.expression ?? expression
        guard let base,
              let path = Self.sourceTypePath(base),
              let name = path.last
        else { return nil }
        let qualification = Array(path.dropLast())
        return qualification.isEmpty || qualification == ["SwiftTLA"] ? name : nil
    }

    struct TypedFacadeType {
        let source: Syntax
        let name: String
        let arguments: [TypeSyntax]

        func argument(at index: Int) -> TypeSyntax? {
            arguments.indices.contains(index) ? arguments[index] : nil
        }

        func terminalArgumentName(at index: Int) -> String? {
            argument(at: index).flatMap(ParserSession.terminalTypeName)
        }

        var renderedSourceName: String? {
            source.hasError ? nil : source.trimmedDescription
        }
    }

    func typedFacadeValueType(
        _ expression: ExprSyntax,
        scope: TypedFacadeScope
    ) -> CompiledValueType? {
        if let input = configurationParameter(expression, in: scope) { return input.type }
        if let field = authoredField(expression, scope: scope) { return field.1 }
        if effectObservation(expression, scope: scope) != nil { return .bool }
        if let domain = builtinDomain(expression, scope: scope) { return domain.type }
        if let checking = decodeCheckingExpression(expression, scope: scope) {
            if case .checkingLevel = checking { return .int }
            if case .checkingDiameter = checking { return .int }
            return .bool
        }
        if decodeStepEnabledness(expression, scope: scope) != nil { return .bool }
        let expression = unparenthesized(expression)
        if decodesHelperBody, let payload = oneOfPayloadValueType(expression, scope: scope) { return payload }
        if let conditional = Self.swiftConditional(expression) {
            return typedFacadeValueType(conditional.then, scope: scope) ?? typedFacadeValueType(conditional.else, scope: scope)
        }
        if expression.is(BooleanLiteralExprSyntax.self) { return .bool }
        if expression.is(StringLiteralExprSyntax.self) { return .string }
        if SourceIntegerLiteral.value(expression) != nil || decodeSwiftIntegerBound(expression, scope: scope) != nil {
            return .int
        }
        if let variant = variantValueType(expression, scope: scope) { return variant }
        if let chosen = chooseCall(expression) { return typedFacadeValueType(chosen.receiver, scope: scope)?.selectedElement }
        if let call = expression.as(FunctionCallExprSyntax.self) {
            return typedCallValueType(call, scope: scope)
        }
        if let array = expression.as(ArrayExprSyntax.self), let first = array.elements.first,
           let element = typedFacadeValueType(first.expression, scope: scope),
           array.elements.allSatisfy({
               // `.aborted` after `Outcome.prepared`: an implicit member takes the first element's type.
               $0.expression.as(MemberAccessExprSyntax.self)?.base == nil && element.enumerationType != nil
                   || typedFacadeValueType($0.expression, scope: scope) == element
           }) {
            return .array(element)
        }
        if let dictionary = expression.as(DictionaryExprSyntax.self),
           case .elements(let entries) = dictionary.content, let first = entries.first,
           let key = typedFacadeValueType(first.key, scope: scope),
           let value = typedFacadeValueType(first.value, scope: scope),
           entries.allSatisfy({ typedFacadeValueType($0.key, scope: scope) == key
               && typedFacadeValueType($0.value, scope: scope) == value }) {
            return .dictionary(key, value)
        }
        if let sequence = expression.as(SequenceExprSyntax.self),
           sequence.elements.contains(where: { $0.as(BinaryOperatorExprSyntax.self)?.operator.text == "..<" }),
           case .letValue = decodeTypedInfix(Array(sequence.elements), scope: scope) {
            return .set(.int)
        }
        if let infix = expression.as(InfixOperatorExprSyntax.self),
           infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text == "..<" {
            return .set(.int)
        }
        let integerOperations = ["+", "-", "*", "/", "%"]
        // Plain Swift `lower..<upper` and `lower...upper`: a range of Ints, read as the set of its members.
        if decodesHelperBody, Self.integerRangeParts(expression) != nil { return .set(.int) }
        if let sequence = expression.as(SequenceExprSyntax.self) {
            let elements = Array(sequence.elements)
            // Precedence changes values, but these operators all preserve the Int type.
            if elements.count >= 3, elements.count % 2 == 1,
               stride(from: 1, to: elements.count, by: 2).allSatisfy({ index in
                   elements[index].as(BinaryOperatorExprSyntax.self).map {
                       integerOperations.contains($0.operator.text)
                   } == true
               }),
               stride(from: 0, to: elements.count, by: 2).allSatisfy({
                   typedFacadeValueType(elements[$0], scope: scope) == .int
               }) { return .int }
        }
        if let infix = expression.as(InfixOperatorExprSyntax.self),
           let operation = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text,
           integerOperations.contains(operation),
           typedFacadeValueType(infix.leftOperand, scope: scope) == .int,
           typedFacadeValueType(infix.rightOperand, scope: scope) == .int { return .int }
        if let prefix = expression.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "-",
           typedFacadeValueType(prefix.expression, scope: scope) == .int { return .int }
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return scope.shape(for: reference)
        }
        if let constant = staticConstant(expression) { return typedFacadeValueType(constant, scope: scope) }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            return typedMemberValueType(member, scope: scope)
        }
        if let chosen = chosenMember(expression) { return typedFacadeValueType(chosen.receiver, scope: scope)?.selectedElement }
        // `dictionary[key]!` in plain Swift: the dictionary's value.
        if decodesHelperBody, let unwrap = expression.as(ForceUnwrapExprSyntax.self),
           unwrap.expression.is(SubscriptCallExprSyntax.self) {
            return typedFacadeValueType(unwrap.expression, scope: scope)
        }
        if let subscriptCall = expression.as(SubscriptCallExprSyntax.self) {
            switch typedFacadeValueType(subscriptCall.calledExpression, scope: scope) {
            case .dictionary(_, let value): return value
            case .array(let element): return element
            default: return nil
            }
        }
        return nil
    }

    private func typedMemberValueType(_ member: MemberAccessExprSyntax, scope: TypedFacadeScope) -> CompiledValueType? {
        if let base = member.base,
           let baseType = typedFacadeValueType(base, scope: scope) {
            let name = member.declName.baseName.sourceIdentifierName
            if let field = baseType.recordFields?.first(where: { $0.name == name }) { return field.type }
            if let projection = tupleProperty(member, baseType: baseType) { return projection.type }
        }
        if let base = member.base,
           member.declName.baseName.sourceIdentifierName == "rawValue",
           let name = typedFacadeValueType(base, scope: scope)?.enumerationType,
           enumDefinition(named: name)?.stringRawValues != nil { return .string }
        if let base = member.base,
           member.declName.baseName.sourceIdentifierName == "keys",
           case .dictionary(let key, _) = typedFacadeValueType(base, scope: scope) {
            return .set(key)
        }
        if decodesHelperBody, let base = member.base,
           member.declName.baseName.sourceIdentifierName == "values",
           case .dictionary(_, let value) = typedFacadeValueType(base, scope: scope) {
            return .set(value)
        }
        if ["expr", "raw", "stateExpr"].contains(member.declName.baseName.sourceIdentifierName),
           let base = member.base {
            return typedFacadeValueType(base, scope: scope)
        }
        if let type = terminalTypeName(in: member.base),
           enumDefinition(named: type) != nil {
            switch member.declName.baseName.sourceIdentifierName {
            case "all": return .set(.named(type))
            case "allCases" where decodesHelperBody: return .array(.named(type))
            default: return .named(type)
            }
        }
        return nil
    }

    private func typedCallValueType(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> CompiledValueType? {
        if let operation = typedInstanceOperator(call, scope: scope) { return operation.result }
        if let (_, function) = linkedLibraryFunction(call, scope: scope),
           let result = function.signature.returnClause?.type {
            return try? sourceTypeResolver.resolve(result)
        }
        if let helper = helperCallValueType(call, scope: scope) { return helper }
        if let arguments = zSequenceWordsArguments(call, scope: scope),
           let element = typedFacadeValueType(arguments.alphabet, scope: scope)?.selectedElement {
            return .set(.dictionary(.int, element))
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           ["first", "second"].contains(member.declName.baseName.sourceIdentifierName),
           call.arguments.count == 1, call.arguments.first?.label == nil,
           let path = member.base.flatMap(Self.sourceTypePath), let root = path.first,
           !scope.containsBinding(named: root),
           let type = try? sourceTypeResolver.resolve(path.joined(separator: ".")),
           case .oneOf = type {
            return type
        }
        if decodesHelperBody, let kind = tupleCallKind(call), kind.initializer,
           let arguments = tupleArguments(call, kind: kind),
           let type = plainTupleType(call, arguments: arguments, scope: scope) { return type }
        if let collection = collectionDomain(call, scope: scope) { return collection.type }
        if decodesHelperBody, call.arguments.first?.label?.text == "uniqueKeysWithValues",
           let mapping = collectionMapping(call, scope: scope),
           let element = typedFacadeValueType(mapping.body, scope: mapping.scope) {
            return .dictionary(mapping.keyType, element)
        }
        if decodesHelperBody, isCollectionConstructor(call, named: "Array", scope: scope),
           call.arguments.map({ $0.label?.text }) == ["repeating", "count"],
           let repeated = call.arguments.first,
           let element = typedFacadeValueType(repeated.expression, scope: scope) { return .array(element) }
        if decodesHelperBody, isCollectionConstructor(call, named: "Set", scope: scope), call.arguments.count == 1,
           let argument = call.arguments.first, argument.label == nil,
           let element = setImageElement(argument.expression, scope: scope) {
            return .set(element)
        }
        // Plain Swift collection tests are Bool, whatever the collection.
        if decodesHelperBody, let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.base != nil,
           ["allSatisfy", "contains", "isSubset", "isSuperset", "isDisjoint"].contains(member.declName.baseName.text) {
            return .bool
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           ["reduce", "foldRight"].contains(member.declName.baseName.sourceIdentifierName),
           let base = member.base, case .array = typedFacadeValueType(base, scope: scope),
           let initial = call.arguments.first {
            return typedFacadeValueType(initial.expression, scope: scope)
        }
        if compilerGrammarName(in: call.calledExpression) == "Expr",
           call.arguments.count == 1, let value = call.arguments.first?.expression {
            if let type = typedFacadeType(call.calledExpression)?.argument(at: 0) {
                return typedFacadeValueType(type)
            }
            return typedFacadeValueType(value, scope: scope)
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           member.declName.baseName.sourceIdentifierName == "assuming",
           member.base != nil,
           call.arguments.count == 1,
           let metatype = call.arguments.first?.expression.as(MemberAccessExprSyntax.self),
           metatype.declName.baseName.sourceIdentifierName == "self",
           let source = metatype.base,
           let name = Self.sourceTypePath(source)?.joined(separator: ".") {
            return try? sourceTypeResolver.resolve(name)
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           let base = member.base, member.declName.baseName.sourceIdentifierName == "head", call.arguments.isEmpty,
           case .array(let element) = typedFacadeValueType(base, scope: scope) { return element }
        if let reference = call.calledExpression.as(DeclReferenceExprSyntax.self),
           scope.recursiveOperator(for: reference) != nil {
            return scope.shape(for: reference)
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           call.arguments.isEmpty,
           let base = member.base,
           case .tuple(let elements) = typedFacadeValueType(base, scope: scope) {
            switch member.declName.baseName.sourceIdentifierName {
            case "first": return elements.first
            case "second": return elements.count > 1 ? elements[1] : nil
            case "third": return elements.count > 2 ? elements[2] : nil
            case "fourth": return elements.count > 3 ? elements[3] : nil
            case "fifth": return elements.count > 4 ? elements[4] : nil
            default: break
            }
        }
        if compilerGrammarName(in: call.calledExpression) == (decodesHelperBody ? "printValue" : "Print"),
           let argument = call.arguments.last, argument.label?.text == "returning" {
            return typedFacadeValueType(argument.expression, scope: scope)
        }
        if compilerGrammarName(in: call.calledExpression) == (decodesHelperBody ? "printValue" : "PrintT") { return .bool }
        if compilerGrammarName(in: call.calledExpression) == "IntRange" { return .set(.int) }
        if compilerGrammarName(in: call.calledExpression) == "RandomSubset",
           let domain = call.arguments.first(where: { $0.label?.text == "from" })?.expression {
            return typedFacadeValueType(domain, scope: scope)
        }
        if compilerGrammarName(in: call.calledExpression) == (decodesHelperBody ? "randomElement" : "RandomElement"),
           let domain = call.arguments.first(where: { $0.label?.text == "from" })?.expression {
            return typedFacadeValueType(domain, scope: scope)?.selectedElement
        }
        if compilerGrammarName(in: call.calledExpression) == "If",
           let thenSyntax = call.arguments.first(where: { $0.label?.text == "then" })?.expression,
           let elseSyntax = call.arguments.first(where: { $0.label?.text == "else" })?.expression,
           let thenType = typedFacadeValueType(thenSyntax, scope: scope),
           thenType == typedFacadeValueType(elseSyntax, scope: scope) {
            return thenType
        }
        if compilerGrammarName(in: call.calledExpression) == "Select",
           let candidates = call.arguments.first(where: { $0.label?.text == "from" })?.expression {
            return typedFacadeValueType(candidates, scope: scope)?.selectedElement
        }
        if compilerGrammarName(in: call.calledExpression) == "Where",
           let candidates = call.arguments.first?.expression {
            return typedFacadeValueType(candidates, scope: scope)
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           ["integerDivided", "modulo", "count"].contains(member.declName.baseName.sourceIdentifierName),
           decodeTypedFacadeValue(ExprSyntax(call), scope: scope) != nil {
            return .int
        }
        if decodeProcessLocalFamily(call) != nil,
           let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           let local = member.base,
           let metatype = call.arguments.first?.expression.as(MemberAccessExprSyntax.self),
           metatype.declName.baseName.sourceIdentifierName == "self",
           let typeSyntax = metatype.base,
           let typeName = typedFacadeType(typeSyntax)?.renderedSourceName
                ?? Self.sourceTypePath(typeSyntax)?.joined(separator: "."),
           let key = try? sourceTypeResolver.resolve(typeName) {
            return .dictionary(key, typedFacadeValueType(local, scope: scope) ?? .unknown)
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           compilerGrammarName(in: member.base) == "ZSequences",
           member.declName.baseName.sourceIdentifierName == "sequences",
           let domain = call.arguments.first?.expression,
           let element = typedFacadeValueType(domain, scope: scope)?.selectedElement {
            return .set(.dictionary(.int, element))
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           compilerGrammarName(in: member.base) == "ZSequences",
           call.arguments.count == 1, let argument = call.arguments.first,
           argument.label?.text == "from",
           let input = typedFacadeValueType(argument.expression, scope: scope) {
            switch (member.declName.baseName.sourceIdentifierName, input) {
            case ("zeroBased", .array(let element)): return .dictionary(.int, element)
            case ("oneBased", .dictionary(.int, let element)): return .array(element)
            default: break
            }
        }
        if compilerGrammarName(in: call.calledExpression) == "Functions",
           let domain = call.arguments.first(where: { $0.label?.text == "from" })?.expression,
           let range = call.arguments.first(where: { $0.label?.text == "to" })?.expression {
            let key = finiteAlgorithmDomain(domain).flatMap { try? sourceTypeResolver.resolve($0.typeName) }
                ?? typedFacadeValueType(domain, scope: scope)?.selectedElement
            let value = finiteAlgorithmDomain(range).flatMap { try? sourceTypeResolver.resolve($0.typeName) }
                ?? typedFacadeValueType(range, scope: scope)?.selectedElement
            if let key, let value { return .set(.dictionary(key, value)) }
        }
        if compilerGrammarName(in: call.calledExpression) == (authoredState.namesFieldsBare ? "sum" : "Sum") { return .int }
        if let record = nominalStructType(call.calledExpression) { return record }
        if decodesHelperBody, isCollectionConstructor(call, named: "Array", scope: scope),
           call.arguments.map({ $0.label?.text }) == ["repeating", "count"], let first = call.arguments.first {
            return typedFacadeValueType(first.expression, scope: scope).map(CompiledValueType.array)
        }
        if isCollectionConstructor(call, named: "Array", scope: scope), call.arguments.count == 1,
           let argument = call.arguments.first, argument.label == nil,
           let shortened = Self.shortenedArrayBase(argument.expression),
           case .array(let element)? = typedFacadeValueType(shortened.base, scope: scope) {
            return .array(element)
        }
        if isCollectionConstructor(call, named: "Array", scope: scope),
           call.calledExpression.is(ArrayExprSyntax.self) {
            return try? sourceTypeResolver.resolve(call.calledExpression.trimmedDescription)
        }
        // `Set(values.compactMap { m -> T? in ... })` in plain Swift: a set of the closure's result type.
        if decodesHelperBody, isCollectionConstructor(call, named: "Set", scope: scope), call.arguments.count == 1,
           let map = call.arguments.first?.expression.as(FunctionCallExprSyntax.self),
           map.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "compactMap",
           let closure = map.trailingClosure ?? map.arguments.first?.expression.as(ClosureExprSyntax.self),
           let result = closure.signature?.returnClause?.type.as(OptionalTypeSyntax.self)?.wrappedType {
            return (try? sourceTypeResolver.resolve(result.trimmedDescription)).map(CompiledValueType.set)
        }
        // Plain `Set(sequence)` takes its element type from the sequence, including an array literal.
        if decodesHelperBody, isCollectionConstructor(call, named: "Set", scope: scope), call.arguments.count == 1,
           !call.calledExpression.is(GenericSpecializationExprSyntax.self),
           let argument = call.arguments.first, argument.label == nil,
           let argumentType = typedFacadeValueType(argument.expression, scope: scope) {
            switch argumentType {
            case .array(let element): return .set(element)
            case .set: return argumentType
            default: break
            }
        }
        if call.calledExpression.is(GenericSpecializationExprSyntax.self),
           isCollectionConstructor(call, named: "Set", scope: scope) || isCollectionConstructor(call, named: "Array", scope: scope) {
            return try? sourceTypeResolver.resolve(call.calledExpression.trimmedDescription)
        }
        if let reference = call.calledExpression.as(DeclReferenceExprSyntax.self) {
            let members = call.arguments.first { $0.label?.text == "of" }?.expression
            let element = members.flatMap { typedFacadeValueType($0, scope: scope)?.selectedElement }
            switch reference.baseName.sourceIdentifierName {
            case "Subsets", "NonEmptySubsets": return .set(.set(element ?? .unknown))
            case "Sequences", "SortedSequences": return .set(.array(element ?? .unknown))
            case "ZeroBasedSequences": return .set(.dictionary(.int, element ?? .unknown))
            case "SequenceMapping":
                guard let closure = call.trailingClosure,
                      let parameter = closureParameterNames(in: closure).first,
                      closure.statements.count == 1,
                      case .expr(let body) = closure.statements.first?.item else { return nil }
                let bodyScope = scope.extending(binding: parameter, to: .variable(parameter), shape: .int)
                return typedFacadeValueType(body, scope: bodyScope).map(CompiledValueType.array)
            default: break
            }
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           member.declName.baseName.sourceIdentifierName == "map",
           let base = member.base, let closure = collectionClosure(in: call, scope: scope) {
            let element: CompiledValueType
            if decodesHelperBody, Self.integerRangeParts(unparenthesized(base)) != nil {
                element = .int
            } else if case .array(let item) = typedFacadeValueType(base, scope: scope) {
                element = item
            } else {
                return nil
            }
            let bodyScope = scope.extending(binding: closure.sourceName, to: .variable(closure.binder), shape: element)
            return .array(typedFacadeValueType(closure.body, scope: bodyScope) ?? .unknown)
        }
        if let type = typedFacadeType(call.calledExpression) {
            let constructor = type.name == "FormalSet" ? "Set" : type.name
            if ["Set", "Array", "Dictionary"].contains(constructor),
               !isCollectionConstructor(call, named: constructor, scope: scope) { return nil }
            return typedFacadeValueType(type)
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           ["at", "head"].contains(member.declName.baseName.sourceIdentifierName),
           let base = member.base,
           case .array(let element) = typedFacadeValueType(base, scope: scope) {
            return element
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           ((member.declName.baseName.sourceIdentifierName == "removing" && call.arguments.first?.label?.text == "at")
            || (member.declName.baseName.sourceIdentifierName == "prefix" && call.arguments.first?.label?.text == "length")
            || (member.declName.baseName.sourceIdentifierName == "tail" && call.arguments.isEmpty)),
           let base = member.base {
            return typedFacadeValueType(base, scope: scope)
        }
        // Each of these returns a collection of its receiver's type.
        let preserving: Set = [
            "prepending", "appending", "concatenating", "selecting", "filter", "filtering", "union", "intersection",
            "subtracting", "inserting", "removing", "updating", "overriding", "updatingValue", "removingValue"
        ]
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           preserving.contains(member.declName.baseName.sourceIdentifierName),
           let base = member.base {
            return typedFacadeValueType(base, scope: scope)
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           let type = typedFacadeType(member.base) {
            return typedFacadeValueType(type)
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           ["mapping", "flatMapping"].contains(member.declName.baseName.sourceIdentifierName),
           let base = member.base,
           let closure = collectionClosure(in: call, scope: scope) {
            let bodyScope = scope.extending(binding: closure.sourceName, to: .variable(closure.binder),
                shape: typedFacadeValueType(base, scope: scope)?.selectedElement)
            let bodyType = typedFacadeValueType(closure.body, scope: bodyScope)
            if member.declName.baseName.sourceIdentifierName == "flatMapping" {
                guard case .set = bodyType else { return nil }
                return bodyType
            }
            return bodyType.map(CompiledValueType.set)
        }
        return nil
    }

    private func collectionClosure(in call: FunctionCallExprSyntax, scope: TypedFacadeScope, argumentLabel: String? = nil)
        -> (body: ExprSyntax, sourceName: String, binder: String)? {
        guard call.additionalTrailingClosures.isEmpty else { return nil }
        let arguments: [LabeledExprSyntax] = call.arguments.filter { !["file", "line", "column"].contains($0.label?.text ?? "") }
        let closure: ClosureExprSyntax
        if arguments.isEmpty, let trailing = call.trailingClosure {
            closure = trailing
        } else if call.trailingClosure == nil, arguments.count == 1, let argument = arguments.first,
                  argument.label?.text == argumentLabel, let explicit = argument.expression.as(ClosureExprSyntax.self) {
            closure = explicit
        } else { return nil }
        guard let body = Self.singleExpression(in: closure.statements) else { return nil }
        let parameters = closureParameterNames(in: closure)
        guard parameters.count == 1 || closure.signature?.parameterClause == nil else { return nil }
        let sourceName = parameters.first ?? "$0"
        let binder = scope.binderName(for: sourceName, in: closure)
        return (body, sourceName, binder)
    }

    private func typedFacadeValueType(_ type: TypedFacadeType) -> CompiledValueType? {
        guard let source = type.renderedSourceName else { return nil }
        return try? sourceTypeResolver.resolve(source)
    }

    /// Swift's conditional `condition ? then : else`. The parse leaves it in a flat operator sequence; `?:` binds
    /// looser than every operator the model language reads, so the condition is everything before the first `?`.
    static func swiftConditional(_ expression: ExprSyntax) -> (condition: ExprSyntax, then: ExprSyntax, else: ExprSyntax)? {
        if let ternary = expression.as(TernaryExprSyntax.self) {
            return (ternary.condition, ternary.thenExpression, ternary.elseExpression)
        }
        guard let sequence = expression.as(SequenceExprSyntax.self) else { return nil }
        let elements = Array(sequence.elements)
        guard let index = elements.firstIndex(where: { $0.is(UnresolvedTernaryExprSyntax.self) }),
              index > 0, index < elements.count - 1,
              let ternary = elements[index].as(UnresolvedTernaryExprSyntax.self) else { return nil }
        func joined(_ part: ArraySlice<ExprSyntax>) -> ExprSyntax? {
            guard let first = part.first else { return nil }
            return part.count == 1 ? first : ExprSyntax(SequenceExprSyntax(elements: ExprListSyntax(Array(part))))
        }
        guard let condition = joined(elements[..<index]), let otherwise = joined(elements[(index + 1)...]) else { return nil }
        return (condition, ternary.thenExpression, otherwise)
    }

    /// `values.dropFirst()` or `values.dropLast()`, the argument of `Array(...)`: the array and which end is dropped.
    static func shortenedArrayBase(_ expression: ExprSyntax) -> (base: ExprSyntax, dropsFirst: Bool)? {
        guard let call = expression.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base else { return nil }
        switch member.declName.baseName.sourceIdentifierName {
        case "dropFirst": return (base, true)
        case "dropLast": return (base, false)
        default: return nil
        }
    }

    private func setImageElement(_ expression: ExprSyntax, scope: TypedFacadeScope) -> CompiledValueType? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              let access = call.calledExpression.as(MemberAccessExprSyntax.self),
              ["map", "flatMap"].contains(access.declName.baseName.text),
              let values = access.base, case .set(let element) = typedFacadeValueType(values, scope: scope),
              let closure = collectionClosure(in: call, scope: scope) else { return nil }
        let inner = scope.extending(binding: closure.sourceName, to: .variable(closure.binder), shape: element)
        if access.declName.baseName.text == "map" { return typedFacadeValueType(closure.body, scope: inner) }
        return setImageElement(closure.body, scope: inner)
            ?? typedFacadeValueType(closure.body, scope: inner)?.selectedElement
    }

    /// Flatten only when Set consumes the result. Outside this position Swift's flatMap
    /// produces an ordered array, which cannot be represented by a union.
    private func flattenedSet(_ map: FunctionCallExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        guard let access = map.calledExpression.as(MemberAccessExprSyntax.self),
              access.declName.baseName.text == "flatMap", let values = access.base,
              case .set(let element) = typedFacadeValueType(values, scope: scope),
              let domain = decodeTypedFacadeValue(values, scope: scope),
              let closure = collectionClosure(in: map, scope: scope) else { return nil }
        let inner = scope.extending(binding: closure.sourceName, to: .variable(closure.binder), shape: element)
        let members: StateExpr
        if let nested = closure.body.as(FunctionCallExprSyntax.self),
           let member = nested.calledExpression.as(MemberAccessExprSyntax.self),
           member.declName.baseName.text == "map", let keys = member.base,
           case .set(let key) = typedFacadeValueType(keys, scope: inner),
           let source = decodeTypedFacadeValue(keys, scope: inner),
           let transform = collectionClosure(in: nested, scope: inner) {
            let leaf = inner.extending(binding: transform.sourceName, to: .variable(transform.binder), shape: key)
            guard let body = decodeTypedFacadeValue(transform.body, scope: leaf) else { return nil }
            members = .setMap(body, transform.binder, source)
        } else if let literals = closure.body.as(ArrayExprSyntax.self) {
            let values = literals.elements.compactMap { decodeTypedFacadeValue($0.expression, scope: inner) }
            guard values.count == literals.elements.count else { return nil }
            members = .setLiteral(values)
        } else {
            guard case .set = typedFacadeValueType(closure.body, scope: inner),
                  let body = decodeTypedFacadeValue(closure.body, scope: inner) else { return nil }
            members = body
        }
        return .unionAll(.setMap(members, closure.binder, domain))
    }

    /// Collection constructors over a set whose elements can be used as unique keys.
    private func decodeHelperCollectionMapping(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        if isCollectionConstructor(call, named: "Set", scope: scope), call.arguments.count == 1,
           let argument = call.arguments.first, argument.label == nil,
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
           let map = argument.expression.as(FunctionCallExprSyntax.self),
           let flattened = flattenedSet(map, scope: scope) { return flattened }
        if let path = Self.sourceTypePath(call.calledExpression), path == ["Swift", "Set"] || path == ["Set"],
           collectionOwnerIsUnbound(path, scope: scope),
           call.arguments.count == 1, let argument = call.arguments.first, argument.label == nil,
           call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
           let map = argument.expression.as(FunctionCallExprSyntax.self),
           let access = map.calledExpression.as(MemberAccessExprSyntax.self),
           access.declName.baseName.text == "compactMap", let values = access.base {
            guard case .set(let elementType) = typedFacadeValueType(values, scope: scope),
                  map.additionalTrailingClosures.isEmpty,
                  let closure = map.trailingClosure ?? map.arguments.first?.expression.as(ClosureExprSyntax.self),
                  map.arguments.count == (map.trailingClosure == nil ? 1 : 0), map.arguments.first?.label == nil else {
                algorithmParseFailure = algorithmParseFailure
                    ?? "compactMap reads a set with one closure, as in `Set(values.compactMap { m in ... })`."
                return nil
            }
            guard let domain = decodeTypedFacadeValue(values, scope: scope) else { return nil }
            return decodeVariantCompactMap(closure, domain: domain, elementType: elementType, scope: scope)
        }
        guard let mapping = collectionMapping(call, scope: scope),
              let domain = decodeTypedFacadeValue(mapping.keys, scope: scope),
              let body = decodeTypedFacadeValue(mapping.body, scope: mapping.scope) else { return nil }
        return mapping.isSet ? .setMap(body, mapping.binder, domain) : .functionLiteral(domain, mapping.binder, body)
    }

    private struct CollectionMapping {
        let isSet: Bool
        let keys: ExprSyntax
        let keyType: CompiledValueType
        let binder: String
        let body: ExprSyntax
        let scope: TypedFacadeScope
    }

    /// Read the same bound key and value for shape inference and emission.
    private func collectionMapping(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> CollectionMapping? {
        guard call.arguments.count == 1, let argument = call.arguments.first,
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let map = argument.expression.as(FunctionCallExprSyntax.self),
              let access = map.calledExpression.as(MemberAccessExprSyntax.self),
              access.declName.baseName.text == "map", let keys = access.base else { return nil }
        let constructor = Self.sourceTypePath(call.calledExpression)
        let isSet = (constructor == ["Swift", "Set"] || constructor == ["Set"])
            && isCollectionConstructor(call, named: "Set", scope: scope)
        let dictionary = (constructor == ["Swift", "Dictionary"] || (decodesHelperBody && constructor == ["Dictionary"]))
            && isCollectionConstructor(call, named: "Dictionary", scope: scope)
        let zeroBasedSequence = !isSet && !dictionary && typedFacadeType(call.calledExpression)?.name == "ZeroBasedSequence"
        guard isSet || dictionary || zeroBasedSequence,
              argument.label?.text == (isSet ? nil : "uniqueKeysWithValues"),
              case .set(let keyType) = typedFacadeValueType(keys, scope: scope),
              !zeroBasedSequence || keyType == .int,
              let closure = collectionClosure(in: map, scope: scope) else { return nil }
        let expression: ExprSyntax
        if isSet {
            expression = closure.body
        } else {
            guard let pair = closure.body.as(TupleExprSyntax.self), pair.elements.count == 2,
                  pair.elements.allSatisfy({ $0.label == nil }),
                  pair.elements.first?.expression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == closure.sourceName,
                  let value = pair.elements.last?.expression else { return nil }
            expression = value
        }
        let binder = structuralBinderName(.expression, of: closure.body)
        return .init(isSet: isSet, keys: keys, keyType: keyType, binder: binder, body: expression,
            scope: scope.extending(binding: closure.sourceName, to: .variable(binder), shape: keyType))
    }

    /// `Array(values.dropFirst())` and `Array(values.dropLast())`: Swift drops nothing from an empty array, where
    /// TLA+ `Tail` is undefined, so an empty array is its own result.
    func decodeShortenedArray(_ expression: ExprSyntax, scope: TypedFacadeScope) -> StateExpr? {
        guard let shortened = Self.shortenedArrayBase(expression),
              case .array? = typedFacadeValueType(shortened.base, scope: scope),
              let base = decodeTypedFacadeValue(shortened.base, scope: scope) else { return nil }
        func shorten(_ sequence: StateExpr) -> StateExpr {
            let length = StateExpr.tupleLength(sequence)
            let rest = shortened.dropsFirst ? StateExpr.tupleTail(sequence) : .tuplePrefix(sequence, .subtract(length, .int(1)))
            return .ifThenElse(.equal(length, .int(0)), sequence, rest)
        }
        if case .variable = base { return shorten(base) }
        let name = StateExpr.freshBoundName("__sequence", avoiding: base.freeVariableNames)
        return .letValue(name, base, shorten(.variable(name)))
    }

    func isCollectionConstructor(_ call: FunctionCallExprSyntax, named name: String, scope: TypedFacadeScope = .empty) -> Bool {
        if name == "Array",
           let array = call.calledExpression.as(ArrayExprSyntax.self),
           array.elements.count == 1,
           case .array = (try? sourceTypeResolver.resolve(array.trimmedDescription)) { return true }
        let base = call.calledExpression.as(GenericSpecializationExprSyntax.self)?.expression ?? call.calledExpression
        guard let path = Self.sourceTypePath(base) else { return false }
        let isSwiftCollection = path == [name] || path == ["Swift", name]
        let isFormalSet = name == "Set" && (path == ["FormalSet"] || path == ["SwiftTLA", "FormalSet"])
        return (isSwiftCollection || isFormalSet) && collectionOwnerIsUnbound(path, scope: scope)
    }

    private func collectionOwnerIsUnbound(_ path: [String], scope: TypedFacadeScope) -> Bool {
        guard let root = path.first else { return false }
        return !scope.containsBinding(named: root) && !sourceScope.containsBinding(named: root)
            && constants.value(named: root) == nil && !primitiveBindings.declares(root)
    }

    func typedFacadeValueType(_ type: TypeSyntax) -> CompiledValueType? {
        try? sourceTypeResolver.resolve(type)
    }

    /// Preserve parsed spelling; the source resolver owns type interpretation.
    static func sourceTypeSpelling(_ type: TypeSyntax) -> String? {
        type.hasError ? nil : type.trimmedDescription
    }

    func typedFacadeType(_ expression: ExprSyntax?) -> TypedFacadeType? {
        guard let generic = expression?.as(GenericSpecializationExprSyntax.self),
              let name = compilerGrammarName(in: generic.expression)
        else { return nil }
        var arguments: [TypeSyntax] = []
        for argument in generic.genericArgumentClause.arguments {
            guard let type = argument.argument.as(TypeSyntax.self) else { return nil }
            arguments.append(type)
        }
        return .init(source: Syntax(generic), name: name, arguments: arguments)
    }

    package static func sourceTypePath(_ expression: ExprSyntax) -> [String]? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            return [reference.baseName.sourceIdentifierName]
        }
        guard let member = expression.as(MemberAccessExprSyntax.self),
              let base = member.base,
              let qualification = sourceTypePath(base)
        else { return nil }
        return qualification + [member.declName.baseName.sourceIdentifierName]
    }

    static func terminalTypeName(_ type: TypeSyntax) -> String? {
        if let identifier = type.as(IdentifierTypeSyntax.self) {
            return identifier.name.text
        }
        if let member = type.as(MemberTypeSyntax.self) {
            return member.name.text
        }
        return nil
    }

    private func tupleCallKind(_ call: FunctionCallExprSyntax) -> (labels: [String], initializer: Bool)? {
        let name: String
        let initializer: Bool
        if let access = call.calledExpression.as(MemberAccessExprSyntax.self),
                  access.declName.baseName.sourceIdentifierName == "literal",
                  let reference = access.base?.as(DeclReferenceExprSyntax.self) {
            name = reference.baseName.sourceIdentifierName
            initializer = false
        } else if let constructor = compilerGrammarName(in: call.calledExpression) {
            name = constructor
            initializer = true
        } else { return nil }
        switch name {
        case "Pair": return (["first", "second"], initializer)
        case "Triple": return (["first", "second", "third"], initializer)
        case "Quadruple": return (["first", "second", "third", "fourth"], initializer)
        case "Quintuple": return (["first", "second", "third", "fourth", "fifth"], initializer)
        default: return nil
        }
    }

    private func tupleArguments(
        _ call: FunctionCallExprSyntax, kind: (labels: [String], initializer: Bool)
    ) -> [ExprSyntax]? {
        guard call.arguments.count == kind.labels.count else { return nil }
        if !kind.initializer { return call.arguments.map(\.expression) }
        let arguments = kind.labels.compactMap { label in
            call.arguments.first(where: { $0.label?.text == label })?.expression
        }
        return arguments.count == kind.labels.count ? arguments : nil
    }

    private func tupleProperty(
        _ member: MemberAccessExprSyntax, baseType: CompiledValueType?
    ) -> (position: Int, type: CompiledValueType)? {
        guard decodesHelperBody, case .tuple(let fields) = baseType,
              let index = ["first", "second", "third", "fourth", "fifth"]
                .firstIndex(of: member.declName.baseName.sourceIdentifierName),
              fields.indices.contains(index) else { return nil }
        return (index + 1, fields[index])
    }

    private func plainTupleType(
        _ call: FunctionCallExprSyntax, arguments: [ExprSyntax], scope: TypedFacadeScope
    ) -> CompiledValueType? {
        if let explicit = typedFacadeType(call.calledExpression), let type = typedFacadeValueType(explicit) { return type }
        let fields = arguments.compactMap { typedFacadeValueType($0, scope: scope) }
        return fields.count == arguments.count ? .tuple(fields) : nil
    }

    private func plainTupleShape(_ type: CompiledValueType) -> FormalValueShape? {
        switch type {
        case .tuple(let fields):
            let shapes = fields.compactMap(plainTupleShape)
            return shapes.count == fields.count ? .tuple(shapes) : nil
        case .array(let item): return plainTupleShape(item).map(FormalValueShape.sequence)
        case .set(let item): return plainTupleShape(item).map(FormalValueShape.set)
        case .dictionary(let key, let value):
            guard let key = plainTupleShape(key), let value = plainTupleShape(value) else { return nil }
            return .function(key: key, value: value)
        default: return try? sourceTypeResolver.formalShape(for: type.swiftType)
        }
    }

    /// Decodes a typed value whose Swift spelling omits its generic arguments
    /// because the surrounding expression already supplies them.
    func decodeTypedDefaultValue(_ expression: ExprSyntax, expectedType: TypeSyntax?) -> StateExpr? {
        guard let expectedType,
              facadeTypeName(expectedType) == "SetExpr",
              let call = expression.as(FunctionCallExprSyntax.self),
              call.arguments.isEmpty,
              call.trailingClosure == nil,
              call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "SetExpr"
        else { return nil }
        return .setLiteral([])
    }

    func facadeTypeName(_ type: TypeSyntax) -> String? {
        if let identifier = type.as(IdentifierTypeSyntax.self),
           identifier.genericArgumentClause != nil {
            return identifier.name.text
        }
        if let member = type.as(MemberTypeSyntax.self),
           member.genericArgumentClause != nil {
            return member.name.text
        }
        return nil
    }

    func decodeTypedSetLiteral(
        _ call: FunctionCallExprSyntax,
        elementType: String?,
        scope: TypedFacadeScope
    ) -> StateExpr? {
        guard call.arguments.allSatisfy({ $0.label == nil }),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty
        else { return nil }
        let elements = call.arguments.compactMap { element in
            if let member = element.expression.as(MemberAccessExprSyntax.self),
               member.base == nil,
               let elementType,
               let value = enumDefinition(named: elementType)?.value(named: member.declName.baseName.sourceIdentifierName) {
                return StateExpr.value(value)
            }
            return decodeTypedFacadeValue(element.expression, scope: scope)
        }
        guard elements.count == call.arguments.count else { return nil }
        return .setLiteral(elements)
    }

    func decodeTypedSetValue(
        _ call: FunctionCallExprSyntax,
        elementType: String?,
        scope: TypedFacadeScope
    ) -> StateExpr? {
        guard case .setLiteral(let elements) = decodeTypedSetLiteral(
            call,
            elementType: elementType,
            scope: scope
        ) else { return nil }
        let values = elements.compactMap { element -> TLAValue? in
            guard case .value(let value) = element else { return nil }
            return value
        }
        guard values.count == elements.count else {
            guard elements.allSatisfy({ $0.freeVariableNames.isEmpty }) else { return nil }
            return .setLiteral(elements)
        }
        return .value(.set(Set(values)))
    }

    func decodeTypedFunctionLiteral(
        _ call: FunctionCallExprSyntax,
        domainType: String?,
        requiresTotalDomain: Bool,
        scope: TypedFacadeScope
    ) -> StateExpr? {
        guard let domainType,
              let domain = enumDefinition(named: domainType)?.finiteValues,
              !domain.isEmpty
        else { return nil }
        if call.arguments.isEmpty, requiresTotalDomain == false {
            return .value(.function([:]))
        }
        var keys: [StateExpr] = []
        var pairs: [StateExpr] = []
        for argument in call.arguments {
            guard let entry = argument.expression.as(TupleExprSyntax.self),
                  entry.elements.count == 2,
                  let key = entry.elements.first.flatMap({
                      decodeTypedFacadeValue(
                          $0.expression,
                          scope: scope,
                          expectedEnumType: domainType
                      )
                  }),
                  let value = entry.elements.dropFirst().first.flatMap({ decodeTypedFacadeValue($0.expression, scope: scope) })
            else { return nil }
            keys.append(key)
            pairs += [.equal(.variable("_typedFunctionEntry"), key), value]
        }
        return .functionLiteral(
            .setLiteral(requiresTotalDomain ? domain.map(StateExpr.value) : keys),
            "_typedFunctionEntry",
            .caseExpr(pairs, nil)
        )
    }

    private func decodeProcessLocalFamily(_ call: FunctionCallExprSyntax) -> StateExpr? {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.sourceIdentifierName == "family",
              call.arguments.count == 1,
              call.arguments.first?.label?.text == "for",
              let local = member.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName
        else {
            return nil
        }
        return .processLocalFamily(local)
    }

    private func decodeZSequencesCall(
        _ call: FunctionCallExprSyntax, decode: (ExprSyntax) -> StateExpr?
    ) -> StateExpr? {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              compilerGrammarName(in: member.base) == "ZSequences",
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
        let signature: (name: String, labels: [String?])
        switch member.declName.baseName.sourceIdentifierName {
        case "sequences": signature = ("ZSeq", ["over"])
        case "indices": signature = ("ZIndices", ["of"])
        case "length": signature = ("ZLen", ["of"])
        case "zeroBased": signature = ("ZSeqFromSeq", ["from"])
        case "oneBased": signature = ("SeqFromZSeq", ["from"])
        case "rotation": signature = ("Rotation", ["of", "leftBy"])
        case "rotations": signature = ("Rotations", ["of"])
        case "lexicographicallyPrecedesOrEquals": signature = ("LexicographicallyPrecedesOrEquals", [nil, nil])
        default: return nil
        }
        guard call.arguments.map({ $0.label?.text }) == signature.labels else { return nil }
        let arguments = call.arguments.compactMap { decode($0.expression) }
        guard arguments.count == signature.labels.count else { return nil }
        if signature.name == "SeqFromZSeq" {
            return ZSequences.oneBasedExpression(from: arguments[0])
        }
        return .recursiveCall(signature.name, arguments)
    }

    func decodeMethodCall(_ memberAccess: MemberAccessExprSyntax, _ call: FunctionCallExprSyntax) -> StateExpr? {
        if let family = decodeProcessLocalFamily(call) {
            return family
        }
        let methodName = memberAccess.declName.baseName.sourceIdentifierName
        let args = Array(call.arguments)
        let base = memberAccess.base
        if compilerGrammarName(in: base) == "ZSequences" {
            return decodeZSequencesCall(call, decode: decodeStateExpr)
        }
        let selfExpr = base.flatMap { decodeStateExpr($0) }
        switch methodName {
        case "isIn", "contains", "union", "intersection", "subtracting", "isSubset", "applying",
             "filtering", "mapping", "prepending", "appending", "concatenating":
            guard let selfExpr, let arg = args.first?.expression, let argExpr = decodeStateExpr(arg) else { return nil }
            switch methodName {
            case "isIn": return .in(selfExpr, argExpr)
            case "contains": return .in(argExpr, selfExpr)
            case "union": return .union(selfExpr, argExpr)
            case "intersection": return .intersection(selfExpr, argExpr)
            case "subtracting": return .setDifference(selfExpr, argExpr)
            case "isSubset": return .subset(selfExpr, argExpr)
            case "applying": return .functionApply(selfExpr, argExpr)
            case "filtering": return .setFilter(selfExpr, structuralBinderName(.expression, of: call), argExpr)
            case "mapping": return .setMap(argExpr, structuralBinderName(.expression, of: call), selfExpr)
            case "appending": return .tupleAppend(selfExpr, argExpr)
            case "prepending": return .tupleConcatenate(.tupleLiteral([argExpr]), selfExpr)
            default: return .tupleConcatenate(selfExpr, argExpr)
            }
        case "integerDivided", "modulo":
            let isDivision = methodName == "integerDivided"
            guard let selfExpr,
                  args.map({ $0.label?.text }) == [isDivision ? "by" : nil],
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
                  let argument = args.first, let divisor = decodeStateExpr(argument.expression)
            else { return nil }
            return isDivision ? .integerDivide(selfExpr, divisor) : .modulo(selfExpr, divisor)
        case "updated":
            guard let selfExpr, args.count >= 2,
                  let key = decodeStateExpr(args[0].expression),
                  let val = decodeStateExpr(args[1].expression) else { return nil }
            return .except(selfExpr, key, val)
        case "at":
            guard let selfExpr,
                  let idx = args.first?.expression.as(IntegerLiteralExprSyntax.self).flatMap(SourceIntegerLiteral.value)
            else { return nil }
            return .tupleAccess(selfExpr, idx)
        case "set", "tuple":
            guard memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "StateExpr",
                  args.count == 1,
                  let array = args.first?.expression.as(ArrayExprSyntax.self)
            else { return nil }
            let elements = array.elements.compactMap { decodeStateExpr($0.expression) }
            guard elements.count == array.elements.count else { return nil }
            return methodName == "tuple" ? .tupleLiteral(elements) : .setLiteral(elements)
        case "singleton":
            guard memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "StateExpr",
                  args.count == 1,
                  let argument = args.first,
                  let element = decodeStateExpr(argument.expression)
            else { return nil }
            return .setLiteral([element])
        case "record":
            guard memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "StateExpr" else { return nil }
            var fields: [String: StateExpr] = [:]
            for arg in args {
                guard let label = arg.label?.text, let val = decodeStateExpr(arg.expression) else { return nil }
                fields[label] = val
            }
            return StateExpr.record(fields)
        case "variable":
            guard memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "StateExpr",
                  let name = args.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
            else { return nil }
            return .variable(name)
        case "if":
            guard memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "StateExpr",
                  args.count >= 3,
                  let cond = decodeStateExpr(args[0].expression),
                  let thenVal = decodeStateExpr(args[1].expression),
                  let elseVal = decodeStateExpr(args[2].expression) else { return nil }
            return .ifThenElse(cond, thenVal, elseVal)
        case "negate":
            guard memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "StateExpr",
                  let value = args.first.flatMap({ decodeStateExpr($0.expression) })
            else { return nil }
            return .negate(value)
        case "integerRange":
            guard memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "StateExpr",
                  args.count == 2,
                  let lower = decodeStateExpr(args[0].expression),
                  let upper = decodeStateExpr(args[1].expression)
            else { return nil }
            return .integerRange(lower, upper)
        case "enabled":
            guard memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "StateExpr",
                  let action = actionReference(args.first?.expression)
            else { return nil }
            return .enabledAction(action.name)
        case "letValue":
            guard memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "StateExpr",
                  args.count == 3,
                  let name = args[0].expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  let value = decodeStateExpr(args[1].expression),
                  let body = decodeStateExpr(args[2].expression)
            else { return nil }
            return .letValue(name, value, body)
        case "letIn":
            guard memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "StateExpr",
                  args.count == 2,
                  let definitionArray = args[0].expression.as(ArrayExprSyntax.self),
                  let body = decodeStateExpr(args[1].expression)
            else { return nil }
            let definitions = definitionArray.elements.compactMap {
                decodeLocalOperator($0.expression)
            }
            guard definitions.count == definitionArray.elements.count else { return nil }
            return .letIn(definitions, body)
        case "operatorApplication":
            guard memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "StateExpr",
                  args.count == 2,
                  let operation = decodeFormalOperator(args[0].expression),
                  let argumentArray = args[1].expression.as(ArrayExprSyntax.self)
            else { return nil }
            let arguments = argumentArray.elements.compactMap {
                decodeFormalCallArgument($0.expression, valueDecoder: decodeStateExpr)
            }
            guard arguments.count == argumentArray.elements.count else { return nil }
            return .operatorApplication(operation, arguments)
        case "setFilter", "setMap", "forAll":
            guard memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "StateExpr",
                  args.count == 3,
                  let binder = args[1].expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
            else { return nil }
            switch methodName {
            case "setFilter":
                guard let set = decodeStateExpr(args[0].expression),
                      let predicate = decodeStateExpr(args[2].expression) else { return nil }
                return .setFilter(set, binder, predicate)
            case "setMap":
                guard let value = decodeStateExpr(args[0].expression),
                      let set = decodeStateExpr(args[2].expression) else { return nil }
                return .setMap(value, binder, set)
            case "forAll":
                guard let set = decodeStateExpr(args[0].expression),
                      let predicate = decodeStateExpr(args[2].expression) else { return nil }
                return .forAll(set, binder, predicate)
            default:
                return nil
            }
        case "exists", "choose", "any", "functionLiteral":
            guard memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "StateExpr" else { return nil }
            if args.count == 3,
               let binder = args[1].expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
                guard let domain = decodeStateExpr(args[0].expression),
                      let body = decodeStateExpr(args[2].expression) else { return nil }
                switch methodName {
                case "exists": return .exists(domain, binder, body)
                case "choose": return .choose(domain, binder, body)
                case "functionLiteral": return .functionLiteral(domain, binder, body)
                default: return nil
                }
            }
            guard methodName == "any", args.count == 1,
                  let argument = args.first,
                  let domain = decodeStateExpr(argument.expression)
            else { return nil }
            return .choose(domain, structuralBinderName(.expression, of: call), .value(.bool(true)))
        case "firstMatch":
            guard memberAccess.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "StateExpr" else { return nil }
            var pairs: [StateExpr] = []
            var fallback: StateExpr?
            for arg in args {
                if arg.label?.text == "fallback" {
                    fallback = decodeStateExpr(arg.expression)
                } else if let tuple = arg.expression.as(TupleExprSyntax.self) {
                    for elem in tuple.elements { if let p = decodeStateExpr(elem.expression) { pairs.append(p) } }
                }
            }
            return .caseExpr(pairs, fallback)
        default:
            return nil
        }
    }

    private func decodeLocalOperator(_ expression: ExprSyntax) -> LocalOperator? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "LocalOperator",
              let nameSyntax = call.arguments.first?.expression.as(StringLiteralExprSyntax.self)
        else { return nil }

        guard let name = nameSyntax.representedLiteralValue else { return nil }
        let parameters: [String]
        if let parameterSyntax = call.arguments.first(where: { $0.label?.text == "parameters" })?.expression {
            guard let parameterArray = parameterSyntax.as(ArrayExprSyntax.self) else { return nil }
            parameters = parameterArray.elements.compactMap { element in
                element.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
            }
            guard parameters.count == parameterArray.elements.count else { return nil }
        } else {
            parameters = []
        }
        let domain: StateExpr?
        if let domainSyntax = call.arguments.first(where: { $0.label?.text == "domain" })?.expression,
           !domainSyntax.is(NilLiteralExprSyntax.self) {
            guard let decoded = decodeStateExpr(domainSyntax) else { return nil }
            domain = decoded
        } else {
            domain = nil
        }
        guard let bodySyntax = call.arguments.first(where: { $0.label?.text == "body" })?.expression,
              let body = decodeStateExpr(bodySyntax)
        else { return nil }
        return LocalOperator(name, parameters: parameters, domain: domain, body: body)
    }

    /// Decodes higher-order formal operators from their syntax nodes.
    private func decodeFormalOperator(_ expression: ExprSyntax) -> FormalOperator? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              let member = call.calledExpression.as(MemberAccessExprSyntax.self)
        else { return nil }

        switch member.declName.baseName.sourceIdentifierName {
        case "reference":
            guard let name = call.arguments.first?.expression.as(StringLiteralExprSyntax.self)?
                    .representedLiteralValue,
                  let aritySyntax = call.arguments.first(where: { $0.label?.text == "arity" })?
                    .expression.as(IntegerLiteralExprSyntax.self),
                  let arity = SourceIntegerLiteral.value(aritySyntax), arity >= 0
            else { return nil }
            return .reference(name, arity: arity)
        case "lambda":
            guard let lambdaSyntax = call.arguments.first?.expression,
                  let lambda = decodeFormalLambda(lambdaSyntax)
            else { return nil }
            return .lambda(lambda)
        default:
            return nil
        }
    }

    private func decodeFormalLambda(_ expression: ExprSyntax) -> FormalLambda? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "FormalLambda",
              let parameterArray = call.arguments.first(where: { $0.label?.text == "parameters" })?
                .expression.as(ArrayExprSyntax.self),
              let bodySyntax = call.arguments.first(where: { $0.label?.text == "body" })?.expression
        else { return nil }

        let parameters = parameterArray.elements.compactMap { element in
            element.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        }
        guard parameters.count == parameterArray.elements.count,
              !parameters.isEmpty,
              Set(parameters).count == parameters.count,
              let body = decodeStateExpr(bodySyntax)
        else { return nil }
        return FormalLambda(parameters: parameters, body: body)
    }

    private func decodeFormalCallArgument(
        _ expression: ExprSyntax,
        valueDecoder: (ExprSyntax) -> StateExpr?
    ) -> FormalCallArgument? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let argument = call.arguments.first?.expression
        else { return nil }

        switch member.declName.baseName.sourceIdentifierName {
        case "value":
            return valueDecoder(argument).map(FormalCallArgument.value)
        case "operator":
            return decodeFormalOperator(argument).map(FormalCallArgument.operator)
        default:
            return nil
        }
    }

    func decodeInfixExpr(_ elements: [ExprSyntax]) -> StateExpr? {
        decodeInfixExpr(
            elements,
            enumType: { _ in nil },
            decoding: { expression, _ in decodeStateExpr(expression) }
        )
    }

    func decodeInfixExpr(
        _ elements: [ExprSyntax],
        expectedEnumType: String? = nil,
        enumType: (ExprSyntax) -> String?,
        isArray: (ExprSyntax) -> Bool = { _ in false },
        processPositionComparison: (String, ExprSyntax, ExprSyntax) -> StateExpr? = { _, _, _ in nil },
        decoding decodeOperand: (ExprSyntax, String?) -> StateExpr?
    ) -> StateExpr? {
        guard !elements.isEmpty else { return nil }
        if elements.count == 1 {
            return decodeOperand(elements[0], expectedEnumType)
        }
        guard elements.count % 2 == 1 else { return nil }

        // SequenceExprSyntax retains a flat token sequence. Reconstruct
        // Swift precedence before lowering into the formal AST: a left fold
        // would turn `index <= count + 1` into `(index <= count) + 1`.
        func precedence(_ operation: String) -> Int? {
            switch operation {
            case "||": return 1
            case "&&": return 2
            case "==", "!=", "<", "<=", ">", ">=": return 3
            case "...", "..<": return 4
            case "+", "-": return 5
            case "*", "/", "%": return 6
            default: return nil
            }
        }

        let operators = stride(from: 1, to: elements.count, by: 2).compactMap { index -> (Int, String, Int)? in
            guard let operation = elements[index].as(BinaryOperatorExprSyntax.self)?.operator.text,
                  let level = precedence(operation)
            else { return nil }
            return (index, operation, level)
        }
        guard operators.count == (elements.count - 1) / 2,
              let split = operators.min(by: { lhs, rhs in
                  // Equal-precedence Swift operators associate from the left.
                  lhs.2 == rhs.2 ? lhs.0 > rhs.0 : lhs.2 < rhs.2
              })
        else { return nil }

        let lhsElements = Array(elements[..<split.0])
        let rhsElements = Array(elements[(split.0 + 1)...])
        if lhsElements.count == 1, rhsElements.count == 1,
           let comparison = processPositionComparison(split.1, lhsElements[0], rhsElements[0]) {
            return comparison
        }
        let carriesEnumType = split.1 == "==" || split.1 == "!="
        let lhsEnumType = carriesEnumType && rhsElements.count == 1
            ? enumType(rhsElements[0]) ?? expectedEnumType
            : expectedEnumType
        let rhsEnumType = carriesEnumType && lhsElements.count == 1
            ? enumType(lhsElements[0]) ?? expectedEnumType
            : expectedEnumType
        func operand(_ elements: [ExprSyntax], expectedEnumType: String?) -> StateExpr? {
            guard let first = elements.first else { return nil }
            if elements.count == 1 { return decodeOperand(first, expectedEnumType) }
            let syntax = ExprSyntax(SequenceExprSyntax(elements: ExprListSyntax(elements)))
            // A nested presence test belongs to the typed decoder as a whole. Its nil
            // operand has no standalone TLA+ value, even inside a longer Boolean chain.
            if isSwiftIntegerSyntax(syntax) || Self.oneOfPresenceSyntax(syntax) != nil {
                return decodeOperand(syntax, expectedEnumType)
            }
            return decodeInfixExpr(elements, expectedEnumType: expectedEnumType,
                enumType: enumType, isArray: isArray, processPositionComparison: processPositionComparison, decoding: decodeOperand)
        }
        guard let lhs = operand(lhsElements, expectedEnumType: lhsEnumType),
              let rhs = operand(rhsElements, expectedEnumType: rhsEnumType)
        else { return nil }
        if split.1 == "+", isArray(lhsElements[0]) || isArray(rhsElements[0]) {
            return .tupleConcatenate(lhs, rhs)
        }
        return applyInfixOp(split.1, lhs, rhs)
    }

    func applyInfixOp(_ op: String, _ lhs: StateExpr, _ rhs: StateExpr) -> StateExpr? {
        switch op {
        case "+": return .add(lhs, rhs)
        case "-": return .subtract(lhs, rhs)
        case "*": return .multiply(lhs, rhs)
        case "/": return .swiftQuotient(lhs, rhs)
        case "%": return .swiftRemainder(lhs, rhs)
        case "<": return .lessThan(lhs, rhs)
        case "<=": return .lessOrEqual(lhs, rhs)
        case ">": return .greaterThan(lhs, rhs)
        case ">=": return .greaterOrEqual(lhs, rhs)
        case "==": return .equal(lhs, rhs)
        case "!=": return .notEqual(lhs, rhs)
        case "&&": return .and(lhs, rhs)
        case "||": return .or(lhs, rhs)
        case "..<": return formalHalfOpenRange(lhs, rhs)
        case "...":
            // Plain Swift: `lower...upper` over any Int expressions, such as a configuration input.
            if !decodesHelperBody {
                guard case .value(.int) = lhs, case .value(.int) = rhs else { return nil }
            }
            return .integerRange(lhs, rhs)
        default: return nil
        }
    }

}

/// Package parser entry points create a fresh session for each source tree.
package enum ModelParser {
    /// The source and type information for one model parse.
    package struct ParseInput {
        package var name: String
        package var closure: ClosureExprSyntax
        package var modelTypeName: String?
        package var sourceTypes = SourceTypeMetadata()
        package var importedModules: [String: LinkedDeclarations.FormalModule] = [:]
        package var linkedLibrarySources: [String: LinkedDeclarations.LibrarySource] = [:]
        /// The registered State, when the header names one.
        package var authoredState: (header: SpecTypeHeader, state: StructDeclSyntax)?
        package var configurationReceiver: String?
        /// The registered Configuration, when the header names one.
        package var configuration: StructDeclSyntax?
        package var effectBinding: String?
        package var observesTransitionEffects = false
        /// The source location of a choice arm, written into the generated machine.
        package var armLocation: ((Syntax, Syntax) -> String?)?
        /// The authored declaration range of an invariant, written into the generated machine.
        package var invariantLocation: ((Syntax) -> String?)?
        /// The helper functions the closure calls, each after the helpers it calls.
        package var helperFunctions = ModelHelperFunctions.empty
        /// A model written as one struct, read in place of the closure.
        package var structModel: StructModelSyntax?

        package init(name: String, closure: ClosureExprSyntax) {
            self.name = name
            self.closure = closure
        }
    }

    /// Everything the parse of one model read: the specification and the source facts later stages need.
    package struct ParsedSource {
        package let specification: TLASpec
        /// The Swift spelling of each action, keyed by its formal name.
        package let authoredActionNames: [String: String]
        package let configurationFields: [AuthoredStateField]
        package let configurationParameters: [String: (reference: ParameterReference, type: CompiledValueType)]
        package let authoredStateFields: [ParserSession.AuthoredStateBinding.Field]
        let swiftOperationAssumptions: [SwiftOperationAssumption]
        let fieldIdentitySourceActions: [FieldIdentitySourceAction]
        /// The source location of each choice arm, keyed by the arm's ordinal among the model's arms.
        package let branchLocations: [Int: String]
        package let invariantLocations: [String: String]
        package let declarationLocations: DeclarationLocations
        /// For each process turn that takes values earlier turns returned: where each parameter's value waits.
        var processHandedValues: [String: [GeneratedSurface.HandedValue?]] = [:]
        /// Where the calls of the process stand at each turn inside a procedure.
        var processProcedureCalls: GeneratedSurface.ProcedureCalls?
    }

    /// Parses one model and throws the first source diagnostic.
    package static func parse(_ input: ParseInput) throws -> ParsedSource {
        let libraries = ParserSession.readLinkedLibraries(input.linkedLibrarySources)
        func session(_ authoredState: ParserSession.AuthoredStateBinding = .init(),
                     configurationFields: [AuthoredStateField] = []) -> ParserSession {
            ParserSession(sourceTypes: input.sourceTypes, importedModules: input.importedModules,
                linkedLibraries: libraries, modelTypeName: input.modelTypeName, effectBinding: input.effectBinding,
                configurationReceiver: input.configurationReceiver, configurationFields: configurationFields,
                authoredState: authoredState, armLocation: input.armLocation,
                invariantLocation: input.invariantLocation)
        }
        if let model = input.structModel {
            return try parseStructModel(model, input: input, libraries: libraries)
        }
        let authoredState = try input.authoredState.map {
            let parser = session()
            let binding: ParserSession.AuthoredStateBinding
            do {
                binding = try parser.authoredStateBinding($0.header, state: $0.state, closure: input.closure)
            } catch {
                throw parser.linkedLibraryDiagnostic ?? error
            }
            if let diagnostic = parser.linkedLibraryDiagnostic { throw diagnostic }
            return binding
        } ?? .init()
        var configurationFields: [AuthoredStateField] = []
        if let configuration = input.configuration {
            configurationFields = try AuthoredStateField.read(configuration, configuration: true,
                typeParameters: input.sourceTypes.typeParameters)
            guard !configurationFields.isEmpty else {
                throw SourceParseDiagnostic(message: "Omit Configuration for a parameterless model.", source: configuration)
            }
        }
        let parser = session(authoredState, configurationFields: configurationFields)
        let helpers = try parser.helperDefinitions(input.helperFunctions)
        var specification = parser.parseSpecClosure(named: input.name, input.closure)
        if let diagnostic = parser.linkedLibraryDiagnostic ?? specification.diagnostics.first { throw diagnostic }
        try specification.addHelperDefinitions(helpers, declarations: input.helperFunctions)
        specification.moduleInstances += try parser.linkedLibraryInstances()
        specification.observesTransitionEffects = input.observesTransitionEffects
        specification.preferredStart = authoredState.preferredStart
        return ParsedSource(specification: specification, authoredActionNames: parser.authoredActionNames,
            configurationFields: parser.configurationFields, configurationParameters: parser.configurationParameters,
            authoredStateFields: authoredState.fields, swiftOperationAssumptions: [], fieldIdentitySourceActions: [],
            branchLocations: parser.branchLocations, invariantLocations: parser.invariantLocations,
            declarationLocations: parser.declarationLocations)
    }

    package static func parseSpecClosure(
        named name: String,
        _ closure: ClosureExprSyntax,
        sourceTypes: SourceTypeMetadata = .init(),
        linked: [any TLALinked.Type] = TLAStandardLibrary.linked
    ) -> TLASpec {
        ParserSession(sourceTypes: sourceTypes, importedModules: LinkedDeclarations(linked).modules)
            .parseSpecClosure(named: name, closure)
    }

    static func decodeStateExpr(_ expression: ExprSyntax) -> StateExpr? {
        ParserSession().decodeStateExpr(expression)
    }

    static func decodeTypedFacadeValue(
        _ expression: ExprSyntax
    ) -> StateExpr? {
        ParserSession().decodeTypedFacadeValue(expression, scope: .empty)
    }

    static func decodeActionExpr(_ expression: ExprSyntax) -> ActionExpr? {
        ParserSession().decodeActionExpr(expression)
    }

    static func decodeActionFromClosure(_ closure: ClosureExprSyntax) throws(SourceParseDiagnostic) -> ActionExpr {
        try ParserSession().decodeActionFromClosure(closure)
    }

    static func decodeTemporal(_ call: FunctionCallExprSyntax) -> TemporalCondition<StateExpr>? {
        ParserSession().decodeTemporal(call)
    }

}

extension ParserSession {
    func decodeActionExpr(
        _ expression: ExprSyntax,
        scope: TypedFacadeScope = .empty
    ) -> ActionExpr? {
        if let call = expression.as(FunctionCallExprSyntax.self),
           let access = call.calledExpression.as(MemberAccessExprSyntax.self),
           access.declName.baseName.sourceIdentifierName == "update",
           let base = access.base,
           case .variable(let collection)? = decodeTypedFacadeValue(base, scope: scope),
           call.arguments.count == 2,
           let memberSyntax = call.arguments.first?.expression,
           let member = decodeTypedFacadeValue(memberSyntax, scope: scope),
           let valueSyntax = call.arguments.first(where: { $0.label?.text == "to" })?.expression,
           let value = decodeTypedFacadeValue(valueSyntax, scope: scope) {
            return .assign(.named(collection), .except(.variable(collection), member, value))
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let constructor = call.calledExpression.as(MemberAccessExprSyntax.self),
           compilerGrammarName(in: constructor.base) == "ActionExpr",
           constructor.declName.baseName.sourceIdentifierName == "assign",
           call.arguments.count == 2,
           let target = call.arguments.first?.expression.as(FunctionCallExprSyntax.self),
           let selector = target.calledExpression.as(MemberAccessExprSyntax.self),
           selector.base == nil || compilerGrammarName(in: selector.base) == "ActionTarget",
           selector.declName.baseName.sourceIdentifierName == "named",
           target.arguments.count == 1,
           let name = target.arguments.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
           let valueSyntax = call.arguments.last?.expression,
           let value = decodeTypedFacadeValue(valueSyntax, scope: scope) {
            return .assign(.named(name), value)
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let access = call.calledExpression.as(MemberAccessExprSyntax.self),
           access.base?.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == "ActionExpr",
           access.declName.baseName.sourceIdentifierName == "exists",
           let binder = call.arguments.first?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
           let domainSyntax = call.arguments.first(where: { $0.label?.text == "from" })?.expression,
           let domain = decodeTypedFacadeValue(domainSyntax, scope: scope),
           let closure = call.trailingClosure,
           let parameter = closureParameterNames(in: closure).first,
           closureParameterNames(in: closure).count == 1,
           closure.statements.count == 1,
           case .expr(let bodySyntax) = closure.statements.first?.item,
           let body = decodeActionExpr(
                bodySyntax,
                scope: scope.extending(binding: parameter, to: .variable(binder))
           ) {
            return .existsAction(binder, domain, body)
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let access = call.calledExpression.as(MemberAccessExprSyntax.self),
           access.declName.baseName.sourceIdentifierName == "becomes",
           let base = access.base,
           case .variable(let varName)? = decodeTypedFacadeValue(base, scope: scope) {
            if let arg = call.arguments.first?.expression,
               let state = decodeTypedFacadeValue(arg, scope: scope) {
                return .assign(.named(varName), state)
            }
            return nil
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let access = call.calledExpression.as(MemberAccessExprSyntax.self),
           let base = access.base,
           case .variable(let varName)? = decodeTypedFacadeValue(base, scope: scope),
           let elementSyntax = call.arguments.first?.expression,
           let element = decodeTypedFacadeValue(elementSyntax, scope: scope) {
            switch access.declName.baseName.sourceIdentifierName {
            case "inserting":
                return .assign(
                    .named(varName),
                    .union(.variable(varName), .setLiteral([element]))
                )
            case "removing":
                return .assign(
                    .named(varName),
                    .setDifference(.variable(varName), .setLiteral([element]))
                )
            default:
                break
            }
        }
        if let access = expression.as(MemberAccessExprSyntax.self),
           access.declName.baseName.sourceIdentifierName == "stays",
           let base = access.base,
           case .variable(let varName)? = decodeTypedFacadeValue(base, scope: scope) {
            return .unchanged(.named(varName))
        }
        if let call = expression.as(FunctionCallExprSyntax.self),
           let access = call.calledExpression.as(MemberAccessExprSyntax.self),
           access.declName.baseName.sourceIdentifierName == "when" {
            guard call.arguments.count == 1,
                  let condition = call.arguments.first,
                  let outer = decodeTypedFacadeValue(condition.expression, scope: scope),
                  let inner = access.base.flatMap({ decodeActionExpr($0, scope: scope) })
            else { return nil }
            // Merge: inner is always .and(.guard_(innerConditions), innerAction) or just .guard_ + .assign
            // We want: .and(.guard_(outer && innerConditions), innerAction)
            if case .and(.guard_(let innerCond), let innerAction) = inner {
                return .and(.guard_(.and(outer, innerCond)), innerAction)
            }
            return .and(.guard_(outer), inner)
        }
        if let seq = expression.as(SequenceExprSyntax.self) {
            return decodeActionSequence(Array(seq.elements), scope: scope)
        }
        if let infix = expression.as(InfixOperatorExprSyntax.self),
           let opText = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text {
            let leftAction = decodeActionExpr(infix.leftOperand, scope: scope)
            let rightAction = decodeActionExpr(infix.rightOperand, scope: scope)
            let leftState = decodeTypedFacadeValue(infix.leftOperand, scope: scope)
            let rightState = decodeTypedFacadeValue(infix.rightOperand, scope: scope)
            if opText == "||" {
                let l = leftAction ?? leftState.map(ActionExpr.guard_)
                let r = rightAction ?? rightState.map(ActionExpr.guard_)
                if let l, let r { return combineActionOperands(l, r, disjunction: true) }
            }
            if opText == "&&" {
                let l = leftAction ?? leftState.map(ActionExpr.guard_)
                let r = rightAction ?? rightState.map(ActionExpr.guard_)
                if let l, let r { return combineActionOperands(l, r, disjunction: false) }
            }
        }
        if let tuple = expression.as(TupleExprSyntax.self),
           let single = tuple.elements.first?.expression {
            return decodeActionExpr(single, scope: scope)
        }
        if let state = decodeTypedFacadeValue(expression, scope: scope) {
            return .guard_(state)
        }
        return nil
    }

    func decodeActionSequence(
        _ elements: [ExprSyntax],
        scope: TypedFacadeScope = .empty
    ) -> ActionExpr? {
        guard elements.count >= 1 else { return nil }
        if elements.count == 1 { return decodeActionExpr(elements[0], scope: scope) }
        if let orIdx = stride(from: 1, to: elements.count, by: 2).first(where: {
            elements[$0].as(BinaryOperatorExprSyntax.self)?.operator.text == "||"
        }) {
            guard let left = decodeActionSequence(Array(elements[0..<orIdx]), scope: scope),
                  let right = decodeActionSequence(Array(elements[(orIdx + 1)..<elements.count]), scope: scope)
            else { return nil }
            return combineActionOperands(left, right, disjunction: true)
        }
        if let andIdx = stride(from: 1, to: elements.count, by: 2).first(where: {
            elements[$0].as(BinaryOperatorExprSyntax.self)?.operator.text == "&&"
        }) {
            guard let left = decodeActionSequence(Array(elements[0..<andIdx]), scope: scope),
                  let right = decodeActionSequence(Array(elements[(andIdx + 1)..<elements.count]), scope: scope)
            else { return nil }
            return combineActionOperands(left, right, disjunction: false)
        }
        return decodeInfixExpr(
            elements,
            enumType: { typedFacadeValueType($0, scope: scope)?.enumerationType },
            decoding: { decodeTypedFacadeValue($0, scope: scope, expectedEnumType: $1) }
        ).map(ActionExpr.guard_)
    }

    /// Guard nodes retain the state expressions decoded from their operands.
    /// Combining two predicates must retain boolean short-circuit semantics;
    /// an operand containing a transition still composes as an action.
    private func combineActionOperands(
        _ left: ActionExpr,
        _ right: ActionExpr,
        disjunction: Bool
    ) -> ActionExpr {
        if case .guard_(let lhs) = left, case .guard_(let rhs) = right {
            return .guard_(disjunction ? .or(lhs, rhs) : .and(lhs, rhs))
        }
        return disjunction ? .or(left, right) : .and(left, right)
    }

    private func unparenthesized(_ expression: ExprSyntax) -> ExprSyntax {
        var expression = expression
        while let parentheses = expression.as(TupleExprSyntax.self),
              parentheses.elements.count == 1,
              let element = parentheses.elements.first,
              element.label == nil {
            expression = element.expression
        }
        return expression
    }

    func decodeActionFromClosure(
        _ closure: ClosureExprSyntax,
        scope initialScope: TypedFacadeScope = .empty,
        context: String = "Action"
    ) throws(SourceParseDiagnostic) -> ActionExpr {
        func unsupported(_ source: some SyntaxProtocol) -> SourceParseDiagnostic {
            if let expression = source.as(ExprSyntax.self),
               let update = typedUpdateExpression(in: expression) {
                return .init(message: "\(context) contains an unsupported typed update; "
                    + "use a statically named field or finite enum case.", source: update)
            }
            return .init(message: "\(context) contains an unsupported action expression.", source: source)
        }
        var actions: [ActionExpr] = []
        var scope = initialScope
        for statement in closure.statements {
            switch statement.item {
            case .decl(let declaration):
                guard let binding = typedLocalBinding(declaration, scope: scope) else {
                    throw unsupported(declaration)
                }
                scope = scope.extending(binding: binding.name, to: binding.value, shape: binding.shape)
            case .expr(let expression):
                guard let action = decodeActionExpr(expression, scope: scope) else {
                    throw unsupported(expression)
                }
                actions.append(action)
            default:
                throw unsupported(statement.item)
            }
        }
        guard let first = actions.first else {
            guard closure.statements.isEmpty else { throw unsupported(closure) }
            return .guard_(.value(.bool(true)))
        }
        return actions.dropFirst().reduce(first) { .and($0, $1) }
    }

    func typedLocalBinding(
        _ declaration: DeclSyntax,
        scope: TypedFacadeScope
    ) -> (name: String, value: StateExpr, shape: CompiledValueType?)? {
        guard let variable = declaration.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.tokenKind == .keyword(.let),
              variable.bindings.count == 1,
              let binding = variable.bindings.first,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
              let initializer = binding.initializer?.value,
              let value = decodeTypedFacadeValue(initializer, scope: scope,
                requiresFormalResult: requiresFormalIntegerResult(binding.typeAnnotation))
        else { return nil }
        return (name, value, typedFacadeValueType(initializer, scope: scope))
    }

    /// Binds the predicate parameter in the current lexical scope.
    func decodeCollectionPredicate(
        _ call: FunctionCallExprSyntax,
        scope: TypedFacadeScope = .empty
    ) -> StateExpr? {
        guard let access = call.calledExpression.as(MemberAccessExprSyntax.self),
              let collectionReference = access.base?.as(DeclReferenceExprSyntax.self),
              let kind = CollectionPredicateKind(rawValue: access.declName.baseName.sourceIdentifierName),
              let closure = call.trailingClosure
                ?? call.arguments.first?.expression.as(ClosureExprSyntax.self),
              let sourceParameter = Self.collectionPredicateParameter(in: closure),
              closure.statements.count == 1,
              case .expr(let bodySyntax) = closure.statements.first?.item
        else { return nil }

        let shape = scope.shape(for: collectionReference)
        if case .set = shape { return nil }
        if case .array = shape { return nil }
        let sourceName = collectionReference.baseName.sourceIdentifierName
        let collection = scope.value(for: collectionReference) ?? .variable(sourceName)
        let parameter = structuralBinderName(.expression, of: closure)
        let selectedValue = StateExpr.functionApply(collection, .variable(parameter))
        let selectedShape: CompiledValueType?
        if case .dictionary(_, let value) = scope.shape(for: collectionReference) {
            selectedShape = value
        } else {
            selectedShape = nil
        }
        guard let body = decodeTypedFacadeValue(
            bodySyntax,
            scope: scope.extending(binding: sourceParameter, to: selectedValue, shape: selectedShape)
        ) else { return nil }

        let domain = StateExpr.domain(collection)
        switch kind {
        case .allSatisfy: return .forAll(domain, parameter, body)
        case .contains: return .exists(domain, parameter, body)
        }
    }

    enum CollectionPredicateKind: String {
        case allSatisfy
        case contains
    }

    func decodeTemporalCondition(_ expression: ExprSyntax, scope: TypedFacadeScope) -> TemporalCondition<StateExpr>? {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              call.additionalTrailingClosures.isEmpty else { return nil }
        let arguments = Array(call.arguments)
        if member.base == nil, member.declName.baseName.sourceIdentifierName == "alwaysStep" {
            guard arguments.count == 1, arguments[0].label?.text == "on",
                  let value = decodeTypedFacadeValue(arguments[0].expression, scope: scope),
                  let closure = call.trailingClosure, closure.statements.count == 1,
                  case .expr(let body) = closure.statements.first?.item else { return nil }
            let parameters = closureParameterNames(in: closure)
            guard parameters.count == 2, Set(parameters).count == 2 else { return nil }
            let shape = typedFacadeValueType(arguments[0].expression, scope: scope)
            let nested = scope.extending(binding: parameters[0], to: value, shape: shape)
                .extending(binding: parameters[1], to: .nextState(value), shape: shape)
            guard let predicate = decodeTypedFacadeValue(body, scope: nested) else { return nil }
            return .always(.stutteringStep(value, predicate))
        }
        guard call.trailingClosure == nil else { return nil }
        if member.base != nil {
            guard member.declName.baseName.sourceIdentifierName == "leadsTo",
                  arguments.count == 1, arguments[0].label == nil else { return nil }
            return decodeTemporal(call, scope: scope)
        }
        switch member.declName.baseName.sourceIdentifierName {
        case "conditional":
            guard arguments.map({ $0.label?.text }) == [nil, "then", "else"],
                  let predicate = decodeTypedFacadeValue(arguments[0].expression, scope: scope),
                  let yes = decodeTemporalCondition(arguments[1].expression, scope: scope),
                  let no = decodeTemporalCondition(arguments[2].expression, scope: scope) else { return nil }
            return .conditional(predicate, then: yes, else: no)
        case "all":
            guard arguments.count == 1, arguments[0].label == nil,
                  let array = arguments[0].expression.as(ArrayExprSyntax.self) else { return nil }
            let values = array.elements.compactMap { decodeTemporalCondition($0.expression, scope: scope) }
            return values.count == array.elements.count ? .all(values) : nil
        case "always", "eventually", "alwaysEventually", "eventuallyAlways", "leadsTo":
            guard arguments.allSatisfy({ $0.label == nil }) else { return nil }
            let values = arguments.compactMap { decodeTypedFacadeValue($0.expression, scope: scope) }
            guard values.count == arguments.count else { return nil }
            switch (member.declName.baseName.sourceIdentifierName, values.count) {
            case ("always", 1): return .always(values[0])
            case ("eventually", 1): return .eventually(values[0])
            case ("alwaysEventually", 1): return .alwaysEventually(values[0])
            case ("eventuallyAlways", 1): return .eventuallyAlways(values[0])
            case ("leadsTo", 2): return .leadsTo(values[0], values[1])
            default: return nil
            }
        default: return nil
        }
    }

    func decodeTemporal(
        _ call: FunctionCallExprSyntax,
        scope: TypedFacadeScope = .empty
    ) -> TemporalCondition<StateExpr>? {
        let operation: String
        let syntax: [ExprSyntax]
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           let base = member.base {
            operation = member.declName.baseName.sourceIdentifierName
            syntax = [base] + call.arguments.map(\.expression)
        } else if let reference = call.calledExpression.as(DeclReferenceExprSyntax.self) {
            operation = reference.baseName.sourceIdentifierName
            syntax = call.arguments.dropFirst().map(\.expression)
        } else {
            return nil
        }
        let values = syntax.compactMap { decodeTypedFacadeValue($0, scope: scope) }
        guard values.count == syntax.count else { return nil }
        switch operation {
        case "leadsTo", "LeadsTo":
            guard values.count == 2 else { return nil }
            return .leadsTo(values[0], values[1])
        case "always", "Always":
            guard values.count == 1 else { return nil }
            return .always(values[0])
        case "eventually", "Eventually":
            guard values.count == 1 else { return nil }
            return .eventually(values[0])
        case "alwaysEventually", "AlwaysEventually":
            guard values.count == 1 else { return nil }
            return .alwaysEventually(values[0])
        case "eventuallyAlways", "EventuallyAlways":
            guard values.count == 1 else { return nil }
            return .eventuallyAlways(values[0])
        default:
            return nil
        }
    }

    func decodeFairness(_ call: FunctionCallExprSyntax, scope: TypedFacadeScope) -> FairnessCondition? {
        guard let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName else {
            return nil
        }
        let condition: FairnessCondition
        let arguments = Array(call.arguments)
        let hasAction = name == "WeakFairness" || name == "StrongFairness"
        if hasAction, arguments.count == 1,
           let group = arguments[0].label?.text, group == "anyOf" || group == "eachOf" {
            guard let array = arguments[0].expression.as(ArrayExprSyntax.self), !array.elements.isEmpty else {
                return nil
            }
            let names = array.elements.compactMap { atomicStepName($0.expression) }
            guard names.count == array.elements.count, Set(names).count == names.count else { return nil }
            if group == "eachOf" {
                return name == "WeakFairness" ? .weakFairnessEachActionGroup(names)
                    : .strongFairnessEachActionGroup(names)
            }
            return name == "WeakFairness" ? .weakFairnessActionGroup(names)
                : .strongFairnessActionGroup(names)
        }
        if name == "WeakFairnessNext", arguments.count == 2,
           arguments[0].label?.text == "on", arguments[1].label?.text == "preserving",
           let projection = decodeTypedFacadeValue(arguments[0].expression, scope: scope),
           let preserved = decodeTypedFacadeValue(arguments[1].expression, scope: scope) {
            return .projected(.weakFairnessNextPreserving(preserved), projection)
        }
        let offset = hasAction ? 1 : 0
        guard arguments.count == offset || arguments.count == offset + 1 else { return nil }
        let eachAction = hasAction && arguments.first?.label?.text == "each"
        if hasAction, arguments.first?.label != nil, !eachAction { return nil }
        switch name {
        case "WeakFairness":
            guard let name = eachAction
                ? atomicStepName(call.arguments.first?.expression)
                : actionName(call.arguments.first?.expression) else { return nil }
            condition = eachAction ? .weakFairnessEachAction(name) : .weakFairness(name)
        case "StrongFairness":
            guard let name = eachAction
                ? atomicStepName(call.arguments.first?.expression)
                : actionName(call.arguments.first?.expression) else { return nil }
            condition = eachAction ? .strongFairnessEachAction(name) : .strongFairness(name)
        case "WeakFairnessNext": condition = .weakFairnessNext
        case "StrongFairnessNext": condition = .strongFairnessNext
        default: return nil
        }
        if eachAction, arguments.count > offset { return nil }
        guard arguments.count > offset else { return condition }
        if name == "WeakFairnessNext", arguments[offset].label?.text == "preserving",
           let value = decodeTypedFacadeValue(arguments[offset].expression, scope: scope) {
            return .weakFairnessNextPreserving(value)
        }
        guard arguments[offset].label?.text == "on",
              let projection = decodeTypedFacadeValue(arguments[offset].expression, scope: scope) else { return nil }
        return .projected(condition, projection)
    }

    func actionReference(_ expression: ExprSyntax?) -> NamedAction? {
        guard let reference = expression?.as(DeclReferenceExprSyntax.self) else { return nil }
        return specBindings.actions[reference.baseName.sourceIdentifierName]
    }

    private func actionName(_ expression: ExprSyntax?) -> String? {
        guard let reference = expression?.as(DeclReferenceExprSyntax.self) else { return nil }
        return specBindings.atomicSteps[reference.baseName.sourceIdentifierName]?.model.label.name
            ?? actionReference(expression)?.name
    }

    private func atomicStepName(_ expression: ExprSyntax?) -> String? {
        guard let reference = expression?.as(DeclReferenceExprSyntax.self) else { return nil }
        return specBindings.atomicSteps[reference.baseName.sourceIdentifierName]?.model.label.name
    }

}

extension CompiledValueType {
    var selectedElement: Self? {
        switch self {
        case .set(let element), .array(let element), .dictionary(_, let element): return element
        default: return nil
        }
    }

    var enumerationType: String? {
        guard case .named(let type) = self else { return nil }
        return type
    }
}
