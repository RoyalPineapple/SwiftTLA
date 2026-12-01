import SwiftCompilerPlugin
import Foundation
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftDiagnostics
import SwiftParser
import SwiftTLA
import SwiftTLACompilerSupport

// MARK: - Shared parsing and verification

struct MacroCompilation {
    let hasPublicActionDeclarations: Bool
    var effectsType: String?
    let typeName: String
    let api: GeneratedMachineAPI
    let program: CompiledProgram
    let directCopySource: DirectCopySource?
    let directCopyLexicalSource: DirectCopyLexicalSource?
    let stackSeedSource: OrderedIntStackSeedSource?
    let procedureLoopSources: [SequentialControlEvidence.ProcedureLoopSource]

    init(typeName: String, program: CompiledProgram, hasPublicActionDeclarations: Bool = false, authoredActionNames: [String: String] = [:], directCopySource: DirectCopySource? = nil,
         directCopyLexicalSource: DirectCopyLexicalSource? = nil,
         stackSeedSource: OrderedIntStackSeedSource? = nil,
         procedureLoopSources: [SequentialControlEvidence.ProcedureLoopSource] = []) throws {
        self.hasPublicActionDeclarations = hasPublicActionDeclarations
        self.typeName = typeName
        self.program = program
        self.directCopySource = directCopySource
        self.directCopyLexicalSource = directCopyLexicalSource
        self.stackSeedSource = stackSeedSource
        self.procedureLoopSources = procedureLoopSources
        api = try GeneratedMachineAPI(layout: program.layout, actions: program.behavior.actions, authoredActionNames: authoredActionNames)
    }
}

enum TLASpecVerifier {
    static func parseAndVerify(_ declaration: some DeclGroupSyntax, locateArm: ((FunctionCallExprSyntax) -> Int?)? = nil) throws -> MacroCompilation {
        guard let declaration = declaration.as(StructDeclSyntax.self) else {
            throw ModelMacroError.invalidHost
        }
        let typeName = declaration.name.text
        let memberList = declaration.memberBlock.members

        guard let source = try Self.findSpec(in: memberList, defaultName: typeName) else {
            throw ModelMacroError.missingSpecification(typeName: typeName)
        }

        let enumInfos = try Self.collectEnumVariables(from: memberList)
        let sourceMetadata = try sourceTypes(in: memberList, enums: enumInfos)
        let parser = ParserSession(sourceTypes: sourceMetadata)
        parser.sourceModelTypeName = typeName
        parser.locateArm = locateArm
        parser.effectBinding = source.effects == nil ? nil : ModelSpecificationSyntax.parameterNames(in: source.closure).last
        var parsed = parser.parseSpecClosure(named: source.name, source.closure)
        parsed.observesTransitionEffects = source.effects != nil
        let procedureLoopSources = SequentialControlEvidence.captureProcedureLoops(source: parsed) {
            parser.actionDeclarationOffset(for: "actions.\($0)")
        }
        do {
            let compilation = try parsed.compile()
            try OrderedIntSourceSyntaxCheck.verify(source.closure, parsed: parsed, enums: enumInfos,
                sourceTypes: sourceMetadata)
            if parsed.variables.isEmpty && parsed.sourceAlgorithms.isEmpty && parsed.assumptions.isEmpty {
                throw ModelMacroError.emptyState
            }
            let directCopySource = parsed.sourceAlgorithms.count == 1
                ? parsed.sourceAlgorithms.first?.model.directScalarCopyInput : nil
            let program = try CompiledProgram(inputs: parser.sourceTypeResolver.resolve(in: compilation))
            let stackSeedSource = OrderedIntStackSeedSource.check(source.closure, program: program)
            var result = try MacroCompilation(
                typeName: typeName, program: program, hasPublicActionDeclarations: !parsed.publicActionDeclarations.isEmpty,
                authoredActionNames: parser.authoredActionNames,
                directCopySource: directCopySource,
                directCopyLexicalSource: directCopySource == nil ? nil : parser.registeredDirectCopyLexicalSource,
                stackSeedSource: stackSeedSource, procedureLoopSources: procedureLoopSources
            )
            result.effectsType = source.effects
            return result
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
            case .nonLiteralSpecification: throw ModelMacroError.nonLiteralSpecification
            case .dynamicModuleName: throw ModelMacroError.dynamicModuleName
            }
        }
    }

    /// Qualified spellings must name the module that owns the recognized type.
    static func inheritedTypeNames(in clause: InheritanceClauseSyntax?) -> Set<String> {
        Set(clause?.inheritedTypes.compactMap { inherited -> String? in
            if let type = inherited.type.as(IdentifierTypeSyntax.self), type.genericArgumentClause == nil {
                return type.name.sourceIdentifierName
            }
            guard let type = inherited.type.as(MemberTypeSyntax.self), type.genericArgumentClause == nil,
                  let module = type.baseType.as(IdentifierTypeSyntax.self), module.genericArgumentClause == nil
            else { return nil }
            let name = type.name.sourceIdentifierName
            switch (module.name.sourceIdentifierName, name) {
            case ("Swift", "Int"), ("Swift", "String"), ("Swift", "CaseIterable"),
                 ("SwiftTLA", "TLAValueType"), ("SwiftTLA", "FiniteTLAValueDomain"), ("SwiftTLA", "NoneEncodedOptionalElement"):
                return name
            default: return nil
            }
        } ?? [])
    }

    static func infersFiniteEnumConformance(_ inheritedNames: Set<String>) -> Bool {
        (inheritedNames.contains("CaseIterable") || inheritedNames.contains("NoneEncodedOptionalElement"))
            && (inheritedNames.contains("Int") || inheritedNames.contains("String"))
            && !inheritedNames.contains("TLAValueType")
            && !inheritedNames.contains("FiniteTLAValueDomain")
    }

    static func collectEnumVariables(from members: MemberBlockItemListSyntax) throws -> [SourceEnum] {
        var enums: [SourceEnum] = []
        for member in members {
            guard let enumDecl = member.decl.as(EnumDeclSyntax.self) else { continue }
            guard let inheritance = enumDecl.inheritanceClause else { continue }

            let inheritedNames = inheritedTypeNames(in: inheritance)
            let intBacked = inheritedNames.contains("Int")
            let stringBacked = inheritedNames.contains("String")
            guard intBacked || stringBacked else { continue }
            let formalValue = inheritedNames.contains("TLAValueType")
                || inheritedNames.contains("FiniteTLAValueDomain")
            let supportsOptional = inheritedNames.contains("NoneEncodedOptionalElement")
            let inferredFiniteDomain = infersFiniteEnumConformance(inheritedNames)
            guard formalValue || inferredFiniteDomain || supportsOptional else {
                continue
            }

            let encoding = try enumEncoding(in: enumDecl, intBacked: intBacked)
            var cases: [(name: String, value: TLAValue)] = []
            var caseNames = Set<String>()
            var caseValues = Set<TLAValue>()
            var nextInteger: Int? = 0
            for caseMember in enumDecl.memberBlock.members {
                guard let caseDecl = caseMember.decl.as(EnumCaseDeclSyntax.self) else { continue }
                for element in caseDecl.elements {
                    let value: TLAValue
                    if let rawValue = element.rawValue?.value {
                        if intBacked,
                           let val = SourceIntegerLiteral.value(rawValue) {
                            value = .int(val)
                            let next = val.addingReportingOverflow(1)
                            nextInteger = next.overflow ? nil : next.partialValue
                        } else if stringBacked,
                                  let raw = rawValue.as(StringLiteralExprSyntax.self),
                                  let val = raw.representedLiteralValue {
                            value = .string(val)
                        } else {
                            throw ModelMacroError.invalidEnumRawValue(
                                typeName: enumDecl.name.sourceIdentifierName,
                                caseName: element.name.sourceIdentifierName)
                        }
                    } else if intBacked {
                        guard let integer = nextInteger else {
                            throw ModelMacroError.invalidEnumRawValue(
                                typeName: enumDecl.name.sourceIdentifierName,
                                caseName: element.name.sourceIdentifierName)
                        }
                        value = .int(integer)
                        let next = integer.addingReportingOverflow(1)
                        nextInteger = next.overflow ? nil : next.partialValue
                    } else {
                        value = .string(element.name.sourceIdentifierName)
                    }
                    let caseName = element.name.sourceIdentifierName
                    let constructor: String
                    switch encoding {
                    case .rawValue(let name): constructor = name
                    case .cases(let names):
                        guard let name = names[caseName] else {
                            throw ModelMacroError.unsupportedEnumEncoding(typeName: enumDecl.name.text)
                        }
                        constructor = name
                    }
                    let encoded: TLAValue
                    if constructor == "constant", case .string(let raw) = value {
                        encoded = .constant(raw)
                    } else if constructor == "canonicalSwiftString", case .string(let raw) = value {
                        encoded = .canonicalSwiftString(raw)
                    } else {
                        encoded = value
                    }
                    guard caseNames.insert(caseName).inserted else {
                        throw ModelMacroError.duplicateEnumCase(typeName: enumDecl.name.sourceIdentifierName, caseName: caseName)
                    }
                    // Normalization must not reject distinct raw declarations.
                    let uniquenessValue = constructor == "canonicalSwiftString" ? value : encoded
                    guard caseValues.insert(uniquenessValue).inserted else {
                        throw ModelMacroError.duplicateEnumRawValue(typeName: enumDecl.name.sourceIdentifierName, caseName: caseName)
                    }
                    cases.append((caseName, encoded))
                }
            }

            if case .cases(let encodings) = encoding, Set(encodings.keys) != caseNames {
                throw ModelMacroError.unsupportedEnumEncoding(typeName: enumDecl.name.text)
            }
            if supportsOptional, cases.contains(where: { $0.value == .string("none") }) {
                throw CompiledValueType.diagnostic("types." + enumDecl.name.text,
                    "the formal string \"none\" is reserved for nil")
            }
            enums.append(SourceEnum(
                typeName: enumDecl.name.text,
                cases: cases,
                finiteValues: try finiteValues(in: enumDecl, cases: cases),
                isFiniteDomain: inheritedNames.contains("FiniteTLAValueDomain") || inferredFiniteDomain || supportsOptional,
                supportsOptional: supportsOptional
            ))
        }
        return enums
    }

    private enum EnumEncoding {
        case rawValue(String)
        case cases([String: String])
    }

    private static func enumEncoding(in declaration: EnumDeclSyntax, intBacked: Bool) throws -> EnumEncoding {
        let encodings = declaration.memberBlock.members.compactMap { $0.decl.as(VariableDeclSyntax.self) }.filter {
            $0.bindings.contains { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "tlaValue" }
        }
        guard let encoding = encodings.first else { return .rawValue(intBacked ? "int" : "canonicalSwiftString") }
        let failure = ModelMacroError.unsupportedEnumEncoding(typeName: declaration.name.text)
        guard encodings.count == 1, encoding.bindings.count == 1,
              !encoding.modifiers.contains(where: { $0.name.text == "static" }),
              let binding = encoding.bindings.first, binding.initializer == nil,
              let accessors = binding.accessorBlock?.accessors else { throw failure }
        let statements: CodeBlockItemListSyntax
        if let body = accessors.as(CodeBlockItemListSyntax.self) {
            statements = body
        } else if let getters = accessors.as(AccessorDeclListSyntax.self), getters.count == 1,
                  let getter = getters.first, getter.accessorSpecifier.tokenKind == .keyword(.get),
                  getter.effectSpecifiers == nil, let body = getter.body {
            statements = body.statements
        } else { throw failure }
        func expression(in statements: CodeBlockItemListSyntax) -> ExprSyntax? {
            guard statements.count == 1, let statement = statements.first else { return nil }
            if case .expr(let value) = statement.item { return value }
            if let statement = statement.item.as(ExpressionStmtSyntax.self) { return statement.expression }
            return statement.item.as(ReturnStmtSyntax.self)?.expression
        }
        guard let body = expression(in: statements) else { throw failure }
        if let choice = body.as(SwitchExprSyntax.self) {
            guard choice.subject.as(DeclReferenceExprSyntax.self)?.baseName.text == "self" else { throw failure }
            var names: [String: String] = [:]
            for branch in choice.cases {
                guard let branch = branch.as(SwitchCaseSyntax.self),
                      let label = branch.label.as(SwitchCaseLabelSyntax.self),
                      let result = expression(in: branch.statements) else { throw failure }
                let constructor = try rawValueEncoding(result, intBacked: intBacked, failure: failure)
                for item in label.caseItems {
                    guard item.whereClause == nil,
                          let pattern = item.pattern.as(ExpressionPatternSyntax.self),
                          let member = pattern.expression.as(MemberAccessExprSyntax.self),
                          member.base == nil,
                          names.updateValue(constructor, forKey: member.declName.baseName.sourceIdentifierName) == nil
                    else { throw failure }
                }
            }
            return .cases(names)
        }
        return .rawValue(try rawValueEncoding(body, intBacked: intBacked, failure: failure))
    }

    private static func rawValueEncoding(_ expression: ExprSyntax, intBacked: Bool,
        failure: ModelMacroError) throws -> String {
        guard let call = expression.as(FunctionCallExprSyntax.self),
              call.arguments.count == 1, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let constructor = call.calledExpression.as(MemberAccessExprSyntax.self),
              constructor.base == nil || constructor.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "TLAValue",
              let argument = call.arguments.first, argument.label == nil else { throw failure }
        let isRawValue = argument.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == "rawValue"
            || argument.expression.as(MemberAccessExprSyntax.self).map {
                $0.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "self"
                    && $0.declName.baseName.text == "rawValue"
            } == true
        let name = constructor.declName.baseName.text
        guard isRawValue, (intBacked ? ["int"] : ["string", "constant"]).contains(name) else { throw failure }
        return name
    }

    private static func finiteValues(
        in enumDecl: EnumDeclSyntax,
        cases: [(name: String, value: TLAValue)]
    ) throws -> [TLAValue] {
        let declarations = enumDecl.memberBlock.members.compactMap {
            $0.decl.as(VariableDeclSyntax.self)
        }
        let bindings = declarations.filter {
            $0.modifiers.contains(where: { $0.name.text == "static" })
        }.flatMap { Array($0.bindings) }
        let domains = bindings.filter {
            $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "finiteValues"
        }
        guard let binding = domains.first else { return cases.map(\.value) }
        let failure = ModelMacroError.dynamicFiniteDomain(typeName: enumDecl.name.text)
        guard domains.count == 1,
              declarations.contains(where: {
                  $0.bindingSpecifier.tokenKind == .keyword(.let) && $0.bindings.contains(binding)
              }),
              binding.accessorBlock == nil,
              let initializer = binding.initializer?.value else { throw failure }

        func localName(_ expression: ExprSyntax) -> String? {
            if let reference = expression.as(DeclReferenceExprSyntax.self) {
                return reference.baseName.sourceIdentifierName
            }
            guard let member = expression.as(MemberAccessExprSyntax.self) else { return nil }
            if let base = member.base {
                guard let reference = base.as(DeclReferenceExprSyntax.self),
                      ["Self", enumDecl.name.text].contains(reference.baseName.text) else { return nil }
            }
            return member.declName.baseName.sourceIdentifierName
        }

        if localName(initializer) == "allCases" {
            guard !bindings.contains(where: {
                $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == "allCases"
            }) else { throw failure }
            return cases.map(\.value)
        }
        guard let array = initializer.as(ArrayExprSyntax.self) else { throw failure }
        return try array.elements.map { element in
            guard let name = localName(element.expression),
                  let value = cases.first(where: { $0.name == name })?.value else { throw failure }
            return value
        }
    }

}

enum ModelMacroError: Error, CustomStringConvertible, Equatable {
    case invalidHost
    case missingSpecification(typeName: String)
    case emptyState
    case dynamicModuleName
    case nonLiteralSpecification
    case dynamicFiniteDomain(typeName: String)
    case invalidEnumRawValue(typeName: String, caseName: String)
    case duplicateTypeDeclaration(typeName: String)
    case duplicateEnumCase(typeName: String, caseName: String)
    case duplicateEnumRawValue(typeName: String, caseName: String)
    case unsupportedEnumEncoding(typeName: String)
    case emptyFiniteEnum
    case emptyValueEnum

    var description: String {
        switch self {
        case .invalidHost: "@TLAModel requires a struct"
        case .missingSpecification(let typeName): "\(typeName) must declare a static spec"
        case .emptyState: "The specification must declare at least one state variable"
        case .dynamicFiniteDomain(let typeName): "Enum \(typeName).finiteValues must be an array of its declared cases or synthesized allCases; dynamic or computed domains are not supported"
        case .nonLiteralSpecification: "The static spec getter must contain only a direct #spec declaration, optionally preceded by return, with an inline builder closure and an optional literal module name"
        case .dynamicModuleName: "#spec requires a literal module name"
        case .unsupportedEnumEncoding(let typeName): "Enum \(typeName).tlaValue must encode rawValue as .string, .constant, or .int matching its raw type, directly or through an exhaustive switch self; dynamic encodings are not supported"
        case .duplicateTypeDeclaration(let typeName): "Type '\(typeName)' is declared more than once in the model"
        case .duplicateEnumCase(let typeName, let caseName): "Enum \(typeName) declares case '\(caseName)' more than once"
        case .duplicateEnumRawValue(let typeName, let caseName): "Enum \(typeName) case '\(caseName)' repeats an earlier case's raw value"
        case .invalidEnumRawValue(let typeName, let caseName):
            "Enum \(typeName) case '\(caseName)' requires an integer or string literal raw value"
        case .emptyFiniteEnum: "A SwiftTLA finite enum must declare at least one case"
        case .emptyValueEnum: "A SwiftTLA value enum must declare at least one case"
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
    public static func expansion(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingAttributesFor member: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AttributeSyntax] {
        if let record = member.as(StructDeclSyntax.self) {
            guard !record.hasTLATupleAttribute,
                  !TLASpecVerifier.inheritedTypeNames(in: record.inheritanceClause).contains("TLAValueType"),
                  let source = declaration.memberBlock.members.compactMap({ $0.decl.as(StructDeclSyntax.self) })
                    .first(where: { $0.name.sourceIdentifierName == record.name.sourceIdentifierName }),
                  let model = try? TLASpecVerifier.parseAndVerify(declaration) else { return [] }
            let usedAsState = NativeTypeDeclarations(program: model.program).nominalRecords.contains(where: {
                if case .nominalRecord(let name, _) = $0 { return name == SourceTypeResolver.qualifiedName(of: source) }
                return false
            })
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
        let inheritedNames = TLASpecVerifier.inheritedTypeNames(in: inheritance)
        if TLASpecVerifier.infersFiniteEnumConformance(inheritedNames) {
            guard let model = try? TLASpecVerifier.parseAndVerify(declaration),
                  NativeTypeDeclarations(program: model.program).enumNames.contains(enumDeclaration.name.sourceIdentifierName)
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
            var locations: [Int: String] = [:]
            let model = try TLASpecVerifier.parseAndVerify(declaration) { arm in
                guard let endToken = arm.rightParen,
                      let start = context.location(of: arm.calledExpression, at: .afterLeadingTrivia, filePathMode: .filePath),
                      let end = context.location(of: endToken, at: .beforeTrailingTrivia, filePathMode: .filePath) else { return nil }
                let offset = arm.positionAfterSkippingLeadingTrivia.utf8Offset
                locations[offset] = ".init(file: \(start.file), line: \(start.line), column: \(start.column), endLine: \(end.line), endColumn: \(end.column))"
                return offset
            }
            var emitter = NativeSwiftEmitter(model: model)
            emitter.branchLocations = locations
            if model.program.layout.variables.isEmpty && model.program.behavior.actions.isEmpty {
                return try emitter.assumptionMembers()
            }
            var members = try emitter.machineMembers()
            if isParameterlessRefinementTarget(declaration) {
                members += try emitter.parameterlessRefinementTarget()
            }
            return members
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
        guard TLASpecVerifier.infersFiniteEnumConformance(
            TLASpecVerifier.inheritedTypeNames(in: declaration.inheritanceClause)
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
