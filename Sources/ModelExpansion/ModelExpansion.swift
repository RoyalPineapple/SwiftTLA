import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftDiagnostics
import SwiftTLADeclarationExpansion
import SwiftTLA
import SwiftTLACompilerSupport
import SwiftTLACompiler
import enum SwiftTLAGateCore.Gate

/// The default linked declarations shared by built-in and author-defined model plugins.
public var standardLinkedDeclarations: [any TLALinked.Type] { TLAStandardLibrary.linked }

/// What the built-in model plugin and swifttla-generate link: the standard declarations, and the types and
/// operators the engine models share. An author's plugin does not link the engine's.
package var engineLinkedDeclarations: [any TLALinked.Type] {
    standardLinkedDeclarations + [NumberedGraph.self, EngineGraphs.self, AdmissionRules.self]
}

// MARK: - Macros

/// A model macro, written once here. A plugin supplies only its linked list: the formal modules and shared declarations
/// its models may name. `@TLAModelPlugin` writes it from the plugin's attribute.
public protocol ModelExpansion: MemberMacro, MemberAttributeMacro, ExtensionMacro {
    static var linked: [any TLALinked.Type] { get }
}

private struct DeclarationFacts {
    let records: Set<String>
    let enums: Set<String>
    let hasState: Bool
    let hasMachine: Bool
    let projectsState: Bool
    let carriesStorage: Bool
    let configured: Bool
    let stateIdentityFields: [String]
    let stateFormalNames: [(field: String, formal: String)]
    /// The enums with payloads the model uses: each gets its formal value from `@_TLAVariantValue`.
    let variants: Set<String>
    let configurationIdentityFields: [String]
    let actionIdentityPayloads: [(name: String, positions: [Int])]
    let terminalActionName: String?
    /// The machine builds the author's struct with `init(_swiftTLALoading:)` for each step and claim.
    let loadsAuthoredState: Bool
    /// The model can be a member of a system (`SystemMemberModel`).
    let isSystemMember: Bool

    init(_ model: MacroCompilation, types: NativeTypeDeclarations) {
        records = Set(types.nominalRecords.compactMap {
            if case .nominalRecord(let name, _) = $0 { return name }
            return nil
        })
        // An external output declaration can name a nested enum even when the action passes only nil or [].
        let declared = model.program.enums
        if model.surface.effectsType != nil {
            enums = types.enumNames.union(declared.cases.keys)
            variants = Set(declared.variants.keys)
        } else {
            enums = types.enumNames
            variants = types.enumNames.intersection(declared.variants.keys)
        }
        hasState = !model.program.layout.variables.isEmpty
        hasMachine = model.hasMachine
        projectsState = hasMachine && hasState
        carriesStorage = model.program.layout.variables.contains { !$0.exposesPublicState }
        configured = !model.program.layout.parameters.isEmpty || model.isParameterlessRefinementTarget
        stateIdentityFields = model.authoredStateIdentityFields
        stateFormalNames = model.authoredStateFormalNames
        configurationIdentityFields = model.authoredConfigurationIdentityFields
        actionIdentityPayloads = model.authoredActionIdentityPayloads
        terminalActionName = model.terminalActionName
        loadsAuthoredState = model.surface.authoredStruct != nil
        isSystemMember = model.isSystemMember
    }
}

extension ModelExpansion {
    /// What the attribute and extension roles need from the compiled model. Each role is a separate callback, so
    /// each compiles the declaration again: the facts are a function of the declaration and the plugin's linked list.
    fileprivate static func declarationFacts(_ declaration: some DeclGroupSyntax, ownPart: Bool = false) -> DeclarationFacts? {
        guard declaration.asProtocol(NamedDeclSyntax.self) != nil,
              let model = try? ModelSourceCompiler.parseAndVerify(declaration, linked: linked, ownPart: ownPart)
        else { return nil }
        return DeclarationFacts(model, types: NativeTypeDeclarations(model: model))
    }

    public static func expansion(
        of node: AttributeSyntax,
        attachedTo original: some DeclGroupSyntax,
        providingAttributesFor member: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AttributeSyntax] {
        guard let declaration = try? AuthoredSwiftSource.complete(original),
              SourceDeclarationTypes.attributeName(node) == "_TLAActionPayloads"
                  || (try? ModelSourceCompiler.requireStructAuthoring(declaration)) != nil else { return [] }
        return try expandMemberAttributes(of: node, attachedTo: declaration, providingAttributesFor: member)
    }

    package static func expandMemberAttributes(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingAttributesFor member: some DeclSyntaxProtocol
    ) throws -> [AttributeSyntax] {
        if SourceDeclarationTypes.attributeName(node) == "_TLAActionPayloads" {
            guard declaration.is(EnumDeclSyntax.self) else { return [] }
            let selected = node.arguments?.as(LabeledExprListSyntax.self)?.compactMap {
                $0.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
            } ?? []
            if let record = member.as(StructDeclSyntax.self), selected.contains(record.name.text) { return ["@_TLARecordValue"] }
            if let value = member.as(EnumDeclSyntax.self), selected.contains(value.name.text) {
                let inherited = SourceDeclarationTypes.inheritedTypeNames(in: value.inheritanceClause)
                if SourceDeclarationTypes.infersFiniteEnumConformance(inherited) || inherited.contains("FiniteTLAValueDomain") {
                    return ["@_TLAFiniteEnum"]
                }
                if inherited.contains("TLAValueType") { return ["@_TLAValueEnum"] }
            }
            return []
        }
        // The types of a model with members and an own part are the own part's. A model declared inside is a member.
        if WiredSystemSyntax.recognizes(declaration), let own = (try? WiredSystemSyntax.read(declaration))?.own {
            if let model = member.as(StructDeclSyntax.self), ModelSourceCompiler.modelAttribute(in: model) != nil { return [] }
            // A member and an @Outputs method are no part of the own part. Swift's expansion of the member attributes
            // runs on a copy of the struct, so they are told apart by their marks, not by where they stand.
            if let variable = member.as(VariableDeclSyntax.self), WiredSystemSyntax.isMarkedMember(variable) { return [] }
            if let function = member.as(FunctionDeclSyntax.self), WiredSystemSyntax.isHandler(function) { return [] }
            return try expandMemberAttributes(of: node, attachedTo: own.view, providingAttributesFor: member)
        }
        if let action = member.as(EnumDeclSyntax.self),
           let host = declaration.asProtocol(NamedDeclSyntax.self),
           ModelSourceCompiler.modelHeader(in: declaration)?.actions == action.name.text, let facts = declarationFacts(declaration) {
            let selected = action.memberBlock.members.compactMap { member -> String? in
                if let record = member.decl.as(StructDeclSyntax.self),
                   facts.records.contains(SourceTypeResolver.qualifiedName(of: host) + "." + action.name.text + "." + record.name.text) { return record.name.text }
                if let value = member.decl.as(EnumDeclSyntax.self),
                   facts.enums.contains(action.name.text + "." + value.name.text) { return value.name.text }
                return nil
            }
            let identity = facts.actionIdentityPayloads
            let declaredCases = Set(action.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }
                .flatMap { $0.elements.map { $0.name.sourceIdentifierName } })
            let implicitTerminal = facts.terminalActionName.flatMap { name in
                declaredCases.contains(name) ? nil : name
            }
            if implicitTerminal != nil || !selected.isEmpty || !identity.isEmpty
                || !SourceDeclarationTypes.actionLabelCases(in: action).isEmpty {
                var arguments = selected.map { String(reflecting: $0) }
                if !identity.isEmpty {
                    let entries = identity.map { "\(String(reflecting: $0.name)): \($0.positions)" }
                    arguments.append("formalIdentityPayloads: [\(entries.joined(separator: ", "))]")
                }
                if let implicitTerminal {
                    arguments.append("implicitTerminal: \(String(reflecting: implicitTerminal))")
                }
                return [AttributeSyntax(stringLiteral: "@_TLAActionPayloads(\(arguments.joined(separator: ", ")))")]
            }
        }
        if let record = member.as(StructDeclSyntax.self) {
            if let host = declaration.asProtocol(NamedDeclSyntax.self),
               let header = ModelSourceCompiler.modelHeader(in: declaration),
               record.name.text == header.configuration {
                let namespace = declaration.is(EnumDeclSyntax.self) || ModelSourceCompiler.isStructModel(declaration)
                let owner = host.name.text + (header.state != nil && namespace ? ".Machine" : "")
                let fields = declarationFacts(declaration)?.configurationIdentityFields ?? []
                let names = fields.map { String(reflecting: $0) }.joined(separator: ", ")
                let identity = fields.isEmpty ? "" : ", formalIdentityFields: [\(names)]"
                return [AttributeSyntax(stringLiteral: "@_TLAConfiguration(\(owner).self\(identity))")]
            }
            if declaration.asProtocol(NamedDeclSyntax.self) != nil,
               let header = ModelSourceCompiler.modelHeader(in: declaration),
               record.name.text == header.state {
                // Swift checks nested macro arguments before expanding the peer that supplies the effect family.
                // The State macro emits the family name as a typealias so Swift checks it with the other declarations.
                var arguments = header.effects.map { ["effectsType: " + String(reflecting: $0 + "Requests")] } ?? []
                let facts = declarationFacts(declaration)
                let fields = facts?.stateIdentityFields ?? []
                if !fields.isEmpty {
                    let names = fields.map { String(reflecting: $0) }.joined(separator: ", ")
                    arguments.append("formalIdentityFields: [\(names)]")
                }
                if let names = facts?.stateFormalNames, !names.isEmpty {
                    let entries = names.map { "\(String(reflecting: $0.field)): \(String(reflecting: $0.formal))" }
                    arguments.append("formalNames: [\(entries.joined(separator: ", "))]")
                }
                let suffix = arguments.isEmpty ? "" : "(\(arguments.joined(separator: ", ")))"
                return [AttributeSyntax(stringLiteral: "@_TLAState" + suffix)]
            }
            // Swift can present a generic parameter as a synthetic struct to a member-attribute macro.
            guard !SourceDeclarationTypes.inheritedTypeNames(in: record.inheritanceClause).contains("TLAValueType"),
                  declaration.memberBlock.members.contains(where: {
                      $0.decl.as(StructDeclSyntax.self)?.name.sourceIdentifierName == record.name.sourceIdentifierName
                  }) else { return [] }
            return ModelSourceCompiler.isStructModel(declaration) ? ["@_TLARecordValue"] : []
        }
        if let variant = member.as(EnumDeclSyntax.self),
           declarationFacts(declaration)?.variants.contains(variant.name.sourceIdentifierName) == true {
            return ["@_TLAVariantValue"]
        }
        guard let enumDeclaration = member.as(EnumDeclSyntax.self), enumDeclaration.inheritanceClause != nil,
              let value = NestedValueMacro(enumDeclaration) else { return [] }
        if SourceDeclarationTypes.infersFiniteEnumConformance(
            SourceDeclarationTypes.inheritedTypeNames(in: enumDeclaration.inheritanceClause)),
           declarationFacts(declaration)?.enums.contains(enumDeclaration.name.sourceIdentifierName) != true {
            return []
        }
        return [value.attribute]
    }

    public static func expansion(
        of node: AttributeSyntax, providingMembersOf original: some DeclGroupSyntax,
        conformingTo _: [TypeSyntax], in host: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        let declaration = try AuthoredSwiftSource.complete(original)
        if SourceDeclarationTypes.attributeName(node) != "_TLAActionPayloads" {
            do { try ModelSourceCompiler.requireStructAuthoring(declaration) } catch let diagnostic as SourceParseDiagnostic {
                host.diagnose(parserDiagnostic(diagnostic, in: original))
                return []
            }
            if let model = original.as(StructDeclSyntax.self) {
                let nested = host.lexicalContext.contains { context in
                    guard let outer = context.as(StructDeclSyntax.self), outer.name.text != model.name.text else { return false }
                    // An outer model can carry a macro of the author's own that stands for @TLAModel, so any attribute counts.
                    return !outer.attributes.isEmpty
                }
                Gate.authoringDiagnostics(in: model, nestedInModel: nested).forEach { host.diagnose($0) }
            }
        }
        let members = try emitMembers(of: node, declaration: declaration, original: original, includeSurface: true, in: host)
        guard !members.isEmpty else { return [] }
        return try members + authoringMembers(of: declaration) + outputGraph(of: node, original, in: host)
    }

    /// Initializers and the methods that read each `@In` domain belong to the author's struct so
    /// `Self` and the names of stored properties resolve as they do where the author wrote them.
    private static func authoringMembers(of declaration: some DeclGroupSyntax) throws -> [DeclSyntax] {
        guard let model = declaration.as(StructDeclSyntax.self) else { return [] }
        let view: any DeclGroupSyntax
        let ownPart = WiredSystemSyntax.recognizes(declaration)
        if ownPart {
            guard let own = (try? WiredSystemSyntax.read(declaration))?.own else { return try modelInitializers(model) }
            view = own.view
        } else {
            view = declaration
        }
        let facts = declarationFacts(view, ownPart: ownPart)
        guard facts?.loadsAuthoredState == true,
              let syntax = try StructModelSyntax.read(view) else { return try modelInitializers(model) }
        let initializers = try modelInitializers(model, projectsState: !ownPart && facts?.projectsState == true,
            positionType: !ownPart && facts?.carriesStorage == true ? syntax.refinementPositionType : nil,
            carriesStorage: facts?.carriesStorage == true)
        let calls = model.memberBlock.members.compactMap { item -> String? in
            guard let function = item.decl.as(FunctionDeclSyntax.self),
                  function.attributes.contains(where: { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "Action" }),
                  let result = function.signature.returnClause?.type.trimmedDescription,
                  !["Void", "Swift.Void", "()"].contains(result) else { return nil }
            let head = function.name.text + function.signature.parameterClause.trimmedDescription
            return "func \(head) async throws -> \(result) { SwiftTLA._unavailableProcessCall() }"
        }
        let surface: [DeclSyntax] = calls.isEmpty ? [] : ["struct _LinkedCalls { \(raw: calls.joined(separator: "\n")) }"]
        return initializers + surface + syntax.domainFunctions.map { DeclSyntax(stringLiteral: $0) }
    }

    package static func expandMembers(
        of node: AttributeSyntax, declaration original: some DeclGroupSyntax,
        includeSurface: Bool, in host: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        let declaration = try AuthoredSwiftSource.complete(original)
        let members = try emitMembers(of: node, declaration: declaration, original: original, includeSurface: includeSurface,
            in: host)
        guard !members.isEmpty else { return [] }
        return try members + authoringMembers(of: declaration) + outputGraph(of: node, original, in: host)
    }

    /// The model's `_swiftTLAOutputGraph`: what its actions and `@Outputs` methods say and call, with the line of each
    /// case of a method, so that a loop of owned members' outputs is refused at the author's line.
    private static func outputGraph(
        of node: AttributeSyntax, _ declaration: some DeclGroupSyntax, in context: some MacroExpansionContext
    ) -> [DeclSyntax] {
        // An author's own plugin macro (`@PortModel`) may stand for @TLAModel: any attribute but the payloads one counts.
        guard SourceDeclarationTypes.attributeName(node) != "_TLAActionPayloads", let model = declaration.as(StructDeclSyntax.self)
        else { return [] }
        let line = { (site: Syntax) -> (file: String, line: Int)? in
            guard let location = context.location(of: site, at: .afterLeadingTrivia, filePathMode: .fileID),
                  let file = location.file.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  let line = location.line.as(IntegerLiteralExprSyntax.self).flatMap({ Int($0.literal.text) })
            else { return nil }
            return (file, line)
        }
        let source = OwnedOutputGraphSyntax.declaration(of: model, line: line)
        // #fileID starts with the declaring Swift module, even when #check lives elsewhere.
        let module = line(Syntax(model))?.file.split(separator: "/").first.map(String.init)
        let key = "_record_" + (module ?? "")
        let record: DeclSyntax = """
            @_documentation(visibility: internal)
            public static var _swiftTLAGateRecorded: \(raw: nativeBoolTypeTokens.joined()) {
                SwiftTLAGateRecord().\(raw: key).contains(\(literal: model.name.sourceIdentifierName))
            }
            """
        return [DeclSyntax(stringLiteral: source), record]
            + MovedChecksSyntax.declarations(of: model, line: line).map { DeclSyntax(stringLiteral: $0) }
    }

    private static func emitMembers(
        of node: AttributeSyntax, declaration: some DeclGroupSyntax, original: some DeclGroupSyntax,
        includeSurface: Bool, in host: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        let context: any MacroExpansionContext = original.hasMaximumNestingLevelOverflow
            ? RecoveredExpansionContext(base: host, original: original, reparsed: declaration) : host
        if SourceDeclarationTypes.attributeName(node) == "_TLAActionPayloads" {
            guard var action = declaration.as(EnumDeclSyntax.self) else {
                context.diagnose(Diagnostic(node: Syntax(node),
                    message: ModelDiagnostic("invalid-action-payload-host", message: "@_TLAActionPayloads requires an enum.")))
                return []
            }
            var members: [DeclSyntax] = []
            if let implicitTerminal = node.arguments?.as(LabeledExprListSyntax.self)?.first(where: {
                $0.label?.text == "implicitTerminal"
            })?.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
                // Raw-value synthesis needs a literal on a macro-introduced case.
                let inherited = SourceDeclarationTypes.inheritedTypeNames(in: action.inheritanceClause)
                let terminal: EnumCaseDeclSyntax
                if inherited.contains("String") {
                    terminal = try EnumCaseDeclSyntax("case \(raw: implicitTerminal) = \(literal: implicitTerminal)")
                } else {
                    terminal = try EnumCaseDeclSyntax("case \(raw: implicitTerminal)")
                }
                let item = MemberBlockItemSyntax(decl: terminal)
                action.memberBlock.members.append(item)
                members.append(DeclSyntax(terminal))
            }
            members += IdentityMembers.actions(action, formalPayloads: IdentityMembers.payloads(in: node))
            if let labels = try SourceDeclarationTypes.actionLabels(in: action) {
                let cases = labels.cases.compactMap { entry -> String? in
                    guard case .string(let value) = entry.value else { return nil }
                    return "case `" + entry.name + "` = " + String(reflecting: value)
                }.joined(separator: "\n")
                members.append("public enum Label: String, CaseIterable, Sendable { \(raw: cases) }")
            }
            return members
        }
        // A model with members names them through their types: its machine runs the members' generated machines. Its
        // own part, when it has one, is compiled as a model of its own, from the struct without its members.
        if WiredSystemSyntax.recognizes(declaration) {
            do {
                guard let system = try WiredSystemSyntax.read(declaration), let host = declaration.as(StructDeclSyntax.self)
                else { return [] }
                let sites = Dictionary(uniqueKeysWithValues: system.handlers.compactMap { handler -> (String, String)? in
                    let method = handler.declaration
                    return location(from: method, through: method, in: context).map { (handler.memberHandle, $0) }
                })
                guard let own = system.own else {
                    return try SwiftBackend.systemMembers(system, typeName: host.name.text, own: nil, sites: sites)
                }
                // Blanking the members preserves offsets but creates a new syntax tree.
                let ownContext = RecoveredExpansionContext(base: context, original: declaration, reparsed: own.view)
                return try compiledMembers(of: node, model: own.view, declaration: declaration,
                    includeSurface: includeSurface, ownPart: true, in: ownContext) { model in
                    try SwiftBackend.systemMembers(system, typeName: host.name.text, own: model, sites: sites)
                }
            } catch let diagnostic as SourceParseDiagnostic {
                context.diagnose(parserDiagnostic(diagnostic, in: declaration))
                return []
            }
        }
        return try compiledMembers(of: node, model: declaration, declaration: declaration, includeSurface: includeSurface,
            in: context) { try SwiftBackend.members(for: $0) }
    }

    private static func location(from first: some SyntaxProtocol, through last: some SyntaxProtocol,
                                 in context: any MacroExpansionContext) -> String? {
        guard let start = context.location(of: first, at: .afterLeadingTrivia, filePathMode: .filePath),
              let end = context.location(of: last, at: .beforeTrailingTrivia, filePathMode: .filePath),
              let path = start.file.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              let line = start.line.as(IntegerLiteralExprSyntax.self)?.literal.text,
              let column = start.column.as(IntegerLiteralExprSyntax.self)?.literal.text,
              let endLine = end.line.as(IntegerLiteralExprSyntax.self)?.literal.text,
              let endColumn = end.column.as(IntegerLiteralExprSyntax.self)?.literal.text,
              let line = Int(line), let column = Int(column), let endLine = Int(endLine), let endColumn = Int(endColumn)
        else { return nil }
        let fileID = context.location(of: first)?.file.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        return AuthoredBranchLocationSpelling.literal(file: path, line: line, column: column,
            endLine: endLine, endColumn: endColumn, fileID: fileID)
    }

    /// The members generated from `model`, compiled as a model: `declaration` itself, or the own part of a model with
    /// members, whose offsets are the author's. `emit` writes the machine. A diagnostic is reported at `declaration`.
    private static func compiledMembers(
        of node: AttributeSyntax, model: some DeclGroupSyntax, declaration: some DeclGroupSyntax, includeSurface: Bool,
        ownPart: Bool = false, in context: any MacroExpansionContext, emit: (MacroCompilation) throws -> [DeclSyntax]
    ) throws -> [DeclSyntax] {
        do {
            let compiled = try ModelSourceCompiler.parseAndVerify(model, linked: linked,
                armLocation: { location(from: $0, through: $1, in: context) },
                invariantLocation: { location(from: $0, through: $0, in: context) }, ownPart: ownPart)
            let surface = includeSurface ? try structModelDeclarations(of: node, model, in: context) : []
            return try surface + emit(compiled)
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

extension ModelExpansion {
    /// A struct model's generated State, Configuration and Action, each with the attributes the member-attribute
    /// role gives a written one: Swift does not run that role on members a macro adds.
    static func structModelDeclarations(
        of node: AttributeSyntax, _ declaration: some DeclGroupSyntax, in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        // A model with members declares the types of its own part: the struct without its members.
        let view: any DeclGroupSyntax
        if WiredSystemSyntax.recognizes(declaration) {
            guard let own = try WiredSystemSyntax.read(declaration)?.own else { return [] }
            view = own.view
        } else {
            view = declaration
        }
        guard let model = try StructModelSyntax.read(view) else { return [] }
        return try model.generatedDeclarations().map { generated in
            let attributes = try expansion(of: node, attachedTo: declaration, providingAttributesFor: generated, in: context)
            guard !attributes.isEmpty else { return generated }
            let prefix = attributes.map(\.trimmedDescription).joined(separator: " ")
            return DeclSyntax(stringLiteral: prefix + " " + generated.trimmedDescription)
        }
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

private struct UsePayloadDeliveryReference: FixItMessage {
    let message = "Use the generated payload delivery reference"
    let fixItID = MessageID(domain: "SwiftTLA", id: "use-payload-delivery-reference")
}

package func parserDiagnostic(
    _ diagnostic: SourceParseDiagnostic,
    in declaration: some DeclGroupSyntax
) -> Diagnostic {
    let finder = ParserDiagnosticNodeFinder(
        location: diagnostic.sourceSpan.location
    )
    finder.walk(Syntax(declaration))
    let node = finder.resolvedNode() ?? Syntax(declaration)
    var fixes: [FixIt] = []
    if let replacement = diagnostic.replacementExpression, node.is(MemberAccessExprSyntax.self),
       node.trimmedDescription == diagnostic.source {
        let updated = ExprSyntax(stringLiteral: replacement)
            .with(\.leadingTrivia, node.leadingTrivia)
            .with(\.trailingTrivia, node.trailingTrivia)
        fixes.append(FixIt(message: UsePayloadDeliveryReference(), changes: [.replace(oldNode: node, newNode: Syntax(updated))]))
    }
    return Diagnostic(
        node: node,
        message: ModelDiagnostic("unsupported-spec-expression", message: diagnostic.renderedMessage),
        fixIts: fixes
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

package func modelMacroDiagnostic(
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

extension ModelExpansion {
    public static func expansion(
        of node: AttributeSyntax,
        attachedTo original: some DeclGroupSyntax,
        providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax],
        in context: some MacroExpansionContext
    ) throws -> [ExtensionDeclSyntax] {
        guard let declaration = try? AuthoredSwiftSource.complete(original),
              (try? ModelSourceCompiler.requireStructAuthoring(declaration)) != nil else { return [] }
        let systemMember = protocols.contains { $0.trimmedDescription.split(separator: ".").last == "SystemMemberModel" }
        return try expandModelExtensions(attachedTo: declaration, providingExtensionsOf: type, conforming: !protocols.isEmpty,
            systemMember: systemMember)
    }

    /// The model's conformance, when `conforming` (Swift asks for none the type already has), and the initializer the
    /// machine loads a state into the author's struct with. `systemMember` says that the macro declares the conformance
    /// `SystemMemberModel`, which a model that a system can hold then gets: a macro of a plugin that does not declare
    /// it gives none.
    package static func expandModelExtensions(
        attachedTo declaration: some DeclGroupSyntax, providingExtensionsOf type: some TypeSyntaxProtocol,
        conforming: Bool = true, systemMember: Bool = false
    ) throws -> [ExtensionDeclSyntax] {
        // A wired model is a member of other models: its machine is its `Interleaving`. Its own part's machine loads
        // the author's struct like a model's of `@Action` steps.
        if WiredSystemSyntax.recognizes(declaration) {
            var extensions = systemMember ? [try ExtensionDeclSyntax("extension \(type): SwiftTLA.SystemMemberModel {}")] : []
            let system = try? WiredSystemSyntax.read(declaration)
            // A system with a configuration is built at each state with its configuration and its members, without
            // running the author's init, which builds the members from the start.
            if let system, !system.configuration.isEmpty {
                func name(_ identifier: String) -> String { "`" + identifier + "`" }
                let parameters = ["_swiftTLASystemLoading _swiftTLAConfiguration: Configuration"]
                    + system.members.enumerated().map { index, member in
                        let wrapper = member.isCopies ? "LinkedCopies" : "LinkedDoor"
                        let stored = member.isLinked ? "SwiftTLA.\(wrapper)<\(member.typeName)>" : member.typeName
                        return "\(member.handle) _swiftTLAMember\(index): \(stored)"
                    }
                let assignments = system.configuration.map { "self.\(name($0.name)) = _swiftTLAConfiguration.\(name($0.name))" }
                    // A member's property stores the member in `_name`, which an initializer in an extension sets.
                    + system.members.enumerated().map { "self.\(name("_" + $1.handle)) = _swiftTLAMember\($0)" }
                extensions.append(try loadingExtension(of: type, members: [
                    "fileprivate init(\(parameters.joined(separator: ", "))) {\n\(assignments.joined(separator: "\n"))\n}"
                ]))
            }
            if let own = system?.own, declarationFacts(own.view, ownPart: true)?.loadsAuthoredState == true,
               let syntax = try StructModelSyntax.read(own.view) {
                // An own part that holds no state loads nothing: its members are loaded one by one. A configured model
                // is never loaded from its own part's state alone: its steps load it with its configuration
                // (`_swiftTLASystemLoading`), and its own part holds no state (the reader refuses any).
                let configured = !(system?.configuration.isEmpty ?? true)
                let loading = configured
                    ? "init(_swiftTLALoading _swiftTLAState: \(StructModelSyntax.stateTypeName)) { "
                        + "fatalError(\"A configured model is loaded with its configuration.\") }"
                    : syntax.loadingInitializer ?? "init(_swiftTLALoading _swiftTLAState: \(StructModelSyntax.stateTypeName)) {}"
                extensions.append(try loadingExtension(of: type, members: [loading]))
            }
            return extensions
        }
        guard let facts = declarationFacts(declaration) else { return [] }
        var extensions: [ExtensionDeclSyntax] = []
        // The loading initializer goes in an extension: one in the struct's body would take away its memberwise initializer.
        if facts.loadsAuthoredState, let syntax = try StructModelSyntax.read(declaration), let loading = syntax.loadingInitializer {
            extensions.append(try loadingExtension(of: type, members: [loading]))
        }
        guard conforming else { return extensions }
        if declaration.is(EnumDeclSyntax.self) || ModelSourceCompiler.isStructModel(declaration), facts.hasMachine {
            let member = systemMember && facts.isSystemMember ? ", SwiftTLA.SystemMemberModel" : ""
            return [try ExtensionDeclSyntax("extension \(type): SwiftTLA.ModelDefinition\(raw: member) {}")] + extensions
        }
        guard declaration.is(StructDeclSyntax.self), facts.hasState else { return extensions }
        if !facts.configured {
            return [try ExtensionDeclSyntax("extension \(type): SwiftTLA.StateMachine {}")] + extensions
        }
        return [try ExtensionDeclSyntax("extension \(type): SwiftTLA.StateMachine, SwiftTLA.ConfiguredGeneratedModel {}")]
            + extensions
    }

    /// The extension of the author's struct with the loading initializer and the methods that return each `@In` domain.
    private static func loadingExtension(of type: some TypeSyntaxProtocol, members: [String]) throws -> ExtensionDeclSyntax {
        try ExtensionDeclSyntax("extension \(type) {\n\(raw: members.joined(separator: "\n"))\n}")
    }
}
