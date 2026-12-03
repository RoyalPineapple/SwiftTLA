import SwiftCompilerPlugin
import Foundation
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftDiagnostics
import SwiftParser
import SwiftTLA
import SwiftTLACompilerSupport
import SwiftTLANativeCompiler

// MARK: - Shared parsing and verification

enum TLASpecVerifier {
    static func parseAndVerify(_ declaration: some DeclGroupSyntax, armLocation: ((FunctionCallExprSyntax) -> String?)? = nil) throws -> MacroCompilation {
        try verifiedModel(declaration, armLocation: armLocation) { parsed in
            (try parsed.compile(), ())
        }.model
    }

    static func parseAndVerifyConditionalAssignments(_ declaration: some DeclGroupSyntax) throws
        -> (model: MacroCompilation, evidence: (parsed: TLASpec, returned: TLASpec.AtomicBranchCompilation)) {
        try verifiedModel(declaration, armLocation: nil) { parsed in
            let returned = try parsed.compileRetainingAtomicBranchContinuations(checkingBodyBinderOrdinals: true)
            return (returned.specification, (parsed: parsed, returned: returned))
        }
    }

    private static func verifiedModel<Evidence>(_ declaration: some DeclGroupSyntax,
        armLocation: ((FunctionCallExprSyntax) -> String?)?,
        compile: (TLASpec) throws -> (CompiledSpecification, Evidence)) throws -> (model: MacroCompilation, evidence: Evidence) {
        guard let declaration = declaration.as(StructDeclSyntax.self) else {
            throw ModelMacroError.invalidHost
        }
        let typeName = declaration.name.text
        let memberList = declaration.memberBlock.members

        guard let source = try Self.findSpec(in: memberList, defaultName: typeName) else {
            throw ModelMacroError.missingSpecification(typeName: typeName)
        }

        let sourceMetadata = try SourceDeclarationTypes.metadata(in: memberList)
        let enumInfos = sourceMetadata.enums
        let parser = ParserSession(sourceTypes: sourceMetadata)
        parser.sourceModelTypeName = typeName
        var branchLocations: [Int: String] = [:]
        if let armLocation {
            parser.locateArm = { arm in
                guard let location = armLocation(arm) else { return nil }
                let offset = arm.positionAfterSkippingLeadingTrivia.utf8Offset
                branchLocations[offset] = location
                return offset
            }
        }
        parser.effectBinding = source.effects == nil ? nil : ModelSpecificationSyntax.parameterNames(in: source.closure).last
        var parsed = parser.parseSpecClosure(named: source.name, source.closure)
        parsed.observesTransitionEffects = source.effects != nil
        let procedureLoopSources = SequentialControlEvidence.captureProcedureLoops(source: parsed) {
            parser.actionDeclarationOffset(for: "actions.\($0)")
        }
        do {
            let (compilation, evidence) = try compile(parsed)
            try OrderedIntSourceSyntaxCheck.verify(source.closure, parsed: parsed, enums: enumInfos,
                sourceTypes: sourceMetadata)
            if parsed.variables.isEmpty && parsed.sourceAlgorithms.isEmpty && parsed.assumptions.isEmpty {
                throw ModelMacroError.emptyState
            }
            let directCopySource = parsed.sourceAlgorithms.count == 1
                ? parsed.sourceAlgorithms.first?.model.directScalarCopyInput : nil
            let program = try CompiledProgram(inputs: parser.sourceTypeResolver.resolve(in: compilation))
            let stackSeedSource = OrderedIntStackSeedSource.check(source.closure, program: program)
            let model = try MacroCompilation(
                typeName: typeName, program: program, hasPublicActionDeclarations: !parsed.publicActionDeclarations.isEmpty,
                authoredActionNames: parser.authoredActionNames,
                isParameterlessRefinementTarget: ModelMacro.isParameterlessRefinementTarget(declaration),
                branchLocations: branchLocations,
                effectsType: source.effects, directCopySource: directCopySource,
                directCopyLexicalSource: directCopySource == nil ? nil : parser.registeredDirectCopyLexicalSource,
                stackSeedSource: stackSeedSource, procedureLoopSources: procedureLoopSources
            )
            return (model, evidence)
        } catch let diagnostic as CompilationDiagnostic {
            var located = diagnostic
            located.sourceOffset = located.sourceOffset
                ?? parser.stateDeclarationOffset(for: located.path)
                ?? parser.actionDeclarationOffset(for: located.path)
                ?? parser.processDomainOffset(for: located.path)
                ?? parser.propertyDeclarationOffset(for: located.path)
                ?? parser.formalDependencyOffset(for: located.path)
                ?? parser.symmetryDeclarationOffset(for: located.path)
            throw located
        }
    }

    // MARK: - Helpers

    static func findSpec(in members: MemberBlockItemListSyntax, defaultName: String? = nil) throws -> (name: String, closure: ClosureExprSyntax, effects: String?)? {
        do {
            return try ModelSpecificationSyntax.find(in: members, defaultName: defaultName)
        } catch {
            switch error {
            case .multipleEffectDeclarations: throw ModelMacroError.multipleEffectDeclarations
            case .nonLiteralSpecification: throw ModelMacroError.nonLiteralSpecification
            case .dynamicModuleName: throw ModelMacroError.dynamicModuleName
            }
        }
    }

}

// MARK: - Macros

private final class AssumedRecordTypeUse: SyntaxVisitor {
    let name: String
    var found = false

    init(name: String) {
        self.name = name
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard !found,
              let member = node.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.sourceIdentifierName == "assuming",
              node.arguments.count == 1,
              let metatype = node.arguments.first?.expression.as(MemberAccessExprSyntax.self),
              metatype.declName.baseName.sourceIdentifierName == "self",
              let source = metatype.base else { return .visitChildren }
        found = source.as(DeclReferenceExprSyntax.self)?.baseName.sourceIdentifierName == name
            || source.as(MemberAccessExprSyntax.self)?.declName.baseName.sourceIdentifierName == name
        return .visitChildren
    }
}

public struct ModelMacro: MemberMacro, MemberAttributeMacro {
    struct DeclarationFacts {
        let records: Set<String>
        let enums: Set<String>
        let hasState: Bool
        let configured: Bool

        init(_ model: MacroCompilation) {
            let types = NativeTypeDeclarations(program: model.program)
            records = Set(types.nominalRecords.compactMap {
                if case .nominalRecord(let name, _) = $0 { return name }
                return nil
            })
            enums = types.enumNames
            hasState = !model.program.layout.variables.isEmpty
            configured = !model.program.layout.parameters.isEmpty || model.isParameterlessRefinementTarget
        }
    }

    // Macro roles are separate callbacks. Retain one declaration's location-independent facts per worker.
    private struct LastDeclaration {
        let source: [UInt8]
        let owner: [UInt8]
        let facts: DeclarationFacts
    }

    static func declarationFacts(_ declaration: some DeclGroupSyntax, compiled: MacroCompilation? = nil) -> DeclarationFacts? {
        guard let host = declaration.as(StructDeclSyntax.self) else { return nil }
        let cache = Thread.current.threadDictionary
        let key = "SwiftTLA.ModelMacro.lastDeclaration"
        let source = Array(host.description.utf8)
        let owner = Array(SourceTypeResolver.qualifiedName(of: host).utf8)
        if let prior = cache[key] as? LastDeclaration, prior.source == source, prior.owner == owner {
            return prior.facts
        }
        guard let model = compiled ?? (try? TLASpecVerifier.parseAndVerify(host)) else { return nil }
        let facts = DeclarationFacts(model)
        cache[key] = LastDeclaration(source: source, owner: owner, facts: facts)
        return facts
    }

    public static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingAttributesFor member: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AttributeSyntax] {
        if let record = member.as(StructDeclSyntax.self) {
            guard !record.hasTLATupleAttribute,
                  !SourceDeclarationTypes.inheritedTypeNames(in: record.inheritanceClause).contains("TLAValueType"),
                  let source = declaration.memberBlock.members.compactMap({ $0.decl.as(StructDeclSyntax.self) })
                    .first(where: { $0.name.sourceIdentifierName == record.name.sourceIdentifierName }),
                  let facts = declarationFacts(declaration) else { return [] }
            let usedAsState = facts.records.contains(SourceTypeResolver.qualifiedName(of: source))
            if !usedAsState {
                guard let specification = try? TLASpecVerifier.findSpec(in: declaration.memberBlock.members,
                    defaultName: declaration.as(StructDeclSyntax.self)?.name.sourceIdentifierName) else { return [] }
                let use = AssumedRecordTypeUse(name: source.name.sourceIdentifierName)
                use.walk(Syntax(specification.closure))
                guard use.found else { return [] }
            }
            return ["@_TLARecordValue"]
        }
        guard let enumDeclaration = member.as(EnumDeclSyntax.self),
              let inheritance = enumDeclaration.inheritanceClause
        else { return [] }
        let inheritedNames = SourceDeclarationTypes.inheritedTypeNames(in: inheritance)
        if SourceDeclarationTypes.infersFiniteEnumConformance(inheritedNames) {
            guard declarationFacts(declaration)?.enums.contains(enumDeclaration.name.sourceIdentifierName) == true
            else { return [] }
            return ["@_TLAFiniteEnum"]
        }
        let memberNames = Set(enumDeclaration.memberBlock.members.compactMap {
            if let variable = $0.decl.as(VariableDeclSyntax.self) {
                return variable.bindings.compactMap {
                    $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
                }.first
            }
            return nil
        })
        if inheritedNames.contains("FiniteTLAValueDomain"),
           !memberNames.contains("defaultValue"),
           !memberNames.contains("finiteValues") {
            return ["@_TLAFiniteEnum"]
        }
        if inheritedNames.contains("TLAValueType"), !memberNames.contains("defaultValue") {
            return ["@_TLAValueEnum"]
        }
        return []
    }

    public static func expansion(of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax, conformingTo _: [TypeSyntax], in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        guard diagnoseStoredInstanceState(in: declaration, context: context) == false else {
            return []
        }
        do {
            let model = try TLASpecVerifier.parseAndVerify(declaration) { arm in
                guard let endToken = arm.rightParen,
                      let start = context.location(of: arm.calledExpression, at: .afterLeadingTrivia, filePathMode: .filePath),
                      let end = context.location(of: endToken, at: .beforeTrailingTrivia, filePathMode: .filePath) else { return nil }
                return ".init(file: \(start.file), line: \(start.line), column: \(start.column), endLine: \(end.line), endColumn: \(end.column))"
            }
            _ = declarationFacts(declaration, compiled: model)
            return try SwiftNativeCompiler.members(for: model)
        } catch let diagnostic as SourceParseDiagnostic {
            context.diagnose(parserDiagnostic(diagnostic, in: declaration))
            return []
        } catch let diagnostic as CompilationDiagnostic {
            context.diagnose(modelCompilationDiagnostic(diagnostic, in: declaration))
            return []
        } catch let diagnostic as ModelMacroError {
            context.diagnose(modelMacroDiagnostic(diagnostic, in: declaration))
            return []
        } catch {
            throw error
        }
    }
}

public struct FiniteEnumMacro: MemberMacro, ExtensionMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo _: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let enumDeclaration = declaration.as(EnumDeclSyntax.self) else {
            throw ModelMacroError.emptyFiniteEnum
        }
        let cases = enumDeclaration.memberBlock.members.flatMap {
            $0.decl.as(EnumCaseDeclSyntax.self)?.elements.map(\.name.text) ?? []
        }
        guard let firstCase = cases.first else {
            throw ModelMacroError.emptyFiniteEnum
        }
        let finiteValues = cases.map { ".\($0)" }.joined(separator: ", ")
        let memberNames = Set(enumDeclaration.memberBlock.members.flatMap {
            $0.decl.as(VariableDeclSyntax.self)?.bindings.compactMap {
                $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
            } ?? []
        })
        var members: [DeclSyntax] = []
        if !memberNames.contains("defaultValue") {
            members.append("public static var defaultValue: Self { .\(raw: firstCase) }")
        }
        if !memberNames.contains("finiteValues") {
            members.append("public static var finiteValues: [Self] { [\(raw: finiteValues)] }")
        }
        return members
    }

    public static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard SourceDeclarationTypes.infersFiniteEnumConformance(
            SourceDeclarationTypes.inheritedTypeNames(in: declaration.inheritanceClause)
        ) else { return [] }
        return [try ExtensionDeclSyntax("extension \(type): SwiftTLA.FiniteTLAValueDomain {}")]
    }
}

public struct ValueEnumMacro: MemberMacro {
    public static func expansion(
        of node: AttributeSyntax,
        providingMembersOf declaration: some DeclGroupSyntax,
        conformingTo _: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        guard let enumDeclaration = declaration.as(EnumDeclSyntax.self),
              let firstCase = enumDeclaration.memberBlock.members.lazy.compactMap({
                  $0.decl.as(EnumCaseDeclSyntax.self)?.elements.first?.name.text
              }).first
        else {
            throw ModelMacroError.emptyValueEnum
        }
        return ["public static var defaultValue: Self { .\(raw: firstCase) }"]
    }
}

private struct ModelDiagnostic: DiagnosticMessage {
    let message: String
    let diagnosticID: MessageID
    let severity: DiagnosticSeverity = .error

    init(_ id: String, message: String) {
        self.message = message
        diagnosticID = MessageID(domain: "SwiftTLA", id: id)
    }
}

private func diagnoseStoredInstanceState(
    in declaration: some DeclGroupSyntax,
    context: some MacroExpansionContext
) -> Bool {
    for member in declaration.memberBlock.members {
        guard let variable = member.decl.as(VariableDeclSyntax.self),
              !variable.modifiers.contains(where: { $0.name.text == "static" || $0.name.text == "class" }),
              let binding = variable.bindings.first(where: isInstanceStoredBinding) else {
            continue
        }
        context.diagnose(Diagnostic(
            node: Syntax(binding.pattern),
            message: ModelDiagnostic("model-instance-stored-state", message:
                "@TLAModel models cannot declare instance stored properties; model state belongs in the static specification")
        ))
        return true
    }
    return false
}

private func isInstanceStoredBinding(_ binding: PatternBindingSyntax) -> Bool {
    guard let accessorBlock = binding.accessorBlock else { return true }
    guard case .accessors(let accessors) = accessorBlock.accessors else { return false }
    return accessors.contains { accessor in
        accessor.accessorSpecifier.text == "willSet" || accessor.accessorSpecifier.text == "didSet"
    }
}

package func parserDiagnostic(
    _ diagnostic: SourceParseDiagnostic,
    in declaration: some DeclGroupSyntax
) -> Diagnostic {
    let finder = ParserDiagnosticNodeFinder(
        location: diagnostic.sourceSpan.location
    )
    finder.walk(Syntax(declaration))
    return Diagnostic(
        node: finder.resolvedNode() ?? Syntax(declaration),
        message: ModelDiagnostic("unsupported-spec-expression", message: diagnostic.renderedMessage)
    )
}

package func modelCompilationDiagnostic(
    _ diagnostic: CompilationDiagnostic,
    in declaration: some DeclGroupSyntax
) -> Diagnostic {
    let sourceNode: Syntax?
    if let sourceOffset = diagnostic.sourceOffset {
        let finder = ParserDiagnosticNodeFinder(location: .utf8Offset(sourceOffset))
        finder.walk(Syntax(declaration))
        sourceNode = finder.resolvedNode()
    } else {
        sourceNode = nil
    }
    return Diagnostic(
        node: sourceNode ?? Syntax(declaration),
        message: ModelDiagnostic("model-compilation-failure", message:
            "What failed: compilation failed [\(diagnostic.code.rawValue)] at \(diagnostic.stage.rawValue) \(diagnostic.path). "
                + "Where: \(sourceNode == nil ? "this @TLAModel declaration" : "the indicated source declaration"). "
                + "Expected: \(diagnostic.expected). "
                + "Actual: \(diagnostic.actual). Next safe action: \(diagnostic.nextSafeAction)")
    )
}

func modelMacroDiagnostic(
    _ error: ModelMacroError,
    in declaration: some DeclGroupSyntax
) -> Diagnostic {
    Diagnostic(
        node: modelMacroErrorNode(error, in: declaration) ?? Syntax(declaration),
        message: ModelDiagnostic("model-macro-failure", message: error.description)
    )
}

private func modelMacroErrorNode(
    _ error: ModelMacroError,
    in declaration: some DeclGroupSyntax
) -> Syntax? {
    let members = declaration.memberBlock.members
    if case .duplicateTypeDeclaration(let name) = error {
        let names = members.compactMap { member -> TokenSyntax? in
            if let type = member.decl.as(TypeAliasDeclSyntax.self) { return type.name }
            if let type = member.decl.as(StructDeclSyntax.self) { return type.name }
            return member.decl.as(EnumDeclSyntax.self)?.name
        }
        return names.filter { $0.sourceIdentifierName == name }.dropFirst().first.map(Syntax.init)
    }

    let typeName: String
    let bindingName: String?
    let caseName: String?
    switch error {
    case .dynamicFiniteDomain(let name):
        typeName = name; bindingName = "finiteValues"; caseName = nil
    case .unsupportedEnumEncoding(let name):
        typeName = name; bindingName = "tlaValue"; caseName = nil
    case .invalidEnumRawValue(let name, let member),
         .duplicateEnumCase(let name, let member),
         .duplicateEnumRawValue(let name, let member):
        typeName = name; bindingName = nil; caseName = member
    default:
        return nil
    }
    guard let type = members.compactMap({ $0.decl.as(EnumDeclSyntax.self) })
        .first(where: { $0.name.sourceIdentifierName == typeName }) else { return nil }
    if let bindingName {
        let bindings = type.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }
            .flatMap { Array($0.bindings) }
        return bindings.last(where: {
            $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName == bindingName
        }).map { Syntax($0.pattern) }
    }
    let cases = type.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }
        .flatMap { Array($0.elements) }
    return cases.last(where: { $0.name.sourceIdentifierName == caseName }).map { Syntax($0.name) }
}

private final class ParserDiagnosticNodeFinder: SyntaxAnyVisitor {
    let location: CompilerSourceSpan.Location
    var node: Syntax?

    init(
        location: CompilerSourceSpan.Location
    ) {
        self.location = location
        super.init(viewMode: .sourceAccurate)
    }

    override func visitAny(_ candidate: Syntax) -> SyntaxVisitorContinueKind {
        guard node == nil else { return .skipChildren }
        let matchesOffset: Bool
        switch location {
        case .utf8Offset(let offset):
            matchesOffset = candidate.positionAfterSkippingLeadingTrivia.utf8Offset == offset
        case .unavailable:
            matchesOffset = false
        }
        if matchesOffset {
            node = candidate
            return .skipChildren
        }
        return .visitChildren
    }

    func resolvedNode() -> Syntax? {
        node
    }
}
