import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftDiagnostics
import SwiftTLADeclarationExpansion
import SwiftTLA
import SwiftTLACompilerSupport
import SwiftTLACompiler
import enum SwiftTLAGateCore.Gate
import struct SwiftTLACheckedModel.Model
import enum SwiftTLACheckedModel.Stmt

/// The default linked declarations shared by built-in and author-defined model plugins.
public var standardLinkedDeclarations: [any TLALinked.Type] { TLAStandardLibrary.linked }

/// What the built-in model plugin and swifttla-generate link: the standard declarations, and the types and
/// operators the engine models share. An author's plugin does not link the engine's.
package var engineLinkedDeclarations: [any TLALinked.Type] {
    // A generation round owns the entire target, including deletions.
    // The installed engine supplies declarations only outside such a round.
    if LinkedDeclarations.sourceDeclarations != nil { return standardLinkedDeclarations }
    return standardLinkedDeclarations + engineSharedDeclarations
}

// MARK: - Macros

/// A model macro, written once here. A plugin supplies only its linked list: the formal modules and shared declarations
/// its models may name. `@TLAModelPlugin` writes it from the plugin's attribute.
public protocol ModelExpansion: MemberMacro, MemberAttributeMacro, ExtensionMacro {
    static var linked: [any TLALinked.Type] { get }
}

extension ModelExpansion {
    public static func expansion(
        of node: AttributeSyntax,
        attachedTo original: some DeclGroupSyntax,
        providingAttributesFor member: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AttributeSyntax] {
        // A member-attribute callback runs once per declaration. Only nested
        // types and asynchronous procedures can receive an attribute here.
        guard member.is(StructDeclSyntax.self) || member.is(EnumDeclSyntax.self)
            || member.as(FunctionDeclSyntax.self)?.signature.effectSpecifiers?.asyncSpecifier != nil else { return [] }
        guard let declaration = try? AuthoredSwiftSource.complete(original),
              SourceDeclarationTypes.attributeName(node) == "_TLAActionPayloads"
                  || (try? ModelSourceCompiler.requireStructAuthoring(declaration)) != nil else { return [] }
        return try expandMemberAttributes(of: node, attachedTo: declaration, providingAttributesFor: member)
    }

    private static func expandMemberAttributes(
        of node: AttributeSyntax,
        attachedTo declaration: some DeclGroupSyntax,
        providingAttributesFor member: some DeclSyntaxProtocol
    ) throws -> [AttributeSyntax] {
        if SourceDeclarationTypes.attributeName(node) == "_TLAActionPayloads" {
            guard declaration.is(EnumDeclSyntax.self) else { return [] }
            let selected = node.arguments?.as(LabeledExprListSyntax.self)?.compactMap {
                $0.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
            } ?? []
            if let record = member.as(StructDeclSyntax.self), selected.contains(record.name.text),
               Gate.modelAttribute(in: record) == nil { return ["@_TLARecordValue"] }
            if let value = member.as(EnumDeclSyntax.self), selected.contains(value.name.text) {
                let inherited = SourceDeclarationTypes.inheritedTypeNames(of: value)
                if SourceDeclarationTypes.infersFiniteEnumConformance(inherited) || inherited.contains("FiniteTLAValueDomain") {
                    return ["@_TLAFiniteEnum"]
                }
                if inherited.contains("TLAValueType") { return ["@_TLAValueEnum"] }
            }
            return []
        }
        if let method = member.as(FunctionDeclSyntax.self), method.signature.effectSpecifiers?.asyncSpecifier != nil,
           !method.attributes.contains(where: { $0.as(AttributeSyntax.self).map(SourceDeclarationTypes.attributeName) == "Process" }),
           let model = declaration.as(StructDeclSyntax.self), Gate.hasMembers(model), awaitsReachedMember(method, in: model) {
            return ["@_TLAProcessWitness"]
        }
        if let record = member.as(StructDeclSyntax.self) {
            // Swift can present a generic parameter as a synthetic struct to a member-attribute macro.
            guard Gate.modelAttribute(in: record) == nil,
                  !SourceDeclarationTypes.inheritedTypeNames(in: record.inheritanceClause).contains("TLAValueType"),
                  declaration.memberBlock.members.contains(where: {
                      $0.decl.as(StructDeclSyntax.self)?.name.sourceIdentifierName == record.name.sourceIdentifierName
                  }) else { return [] }
            return Gate.supportsNestedRecords(declaration) ? ["@_TLARecordValue"] : []
        }
        guard let enumeration = member.as(EnumDeclSyntax.self),
              enumeration.name.text != StructModelSyntax.actionTypeName else { return [] }
        // The model's `@Outputs` enum is expanded by `@Outputs` alone, as it was beside the model.
        if enumeration.attributes.contains(where: {
            guard let attribute = $0.as(AttributeSyntax.self) else { return false }
            return SourceDeclarationTypes.attributeName(attribute) == "Outputs" && attribute.arguments == nil
        }) { return [] }
        if SourceDeclarationTypes.isPayloadEnum(enumeration) {
            let inherited = SourceDeclarationTypes.inheritedTypeNames(in: enumeration.inheritanceClause)
            guard enumeration.genericParameterClause == nil, inherited.contains("Hashable"),
                  !inherited.contains("TLAValueType") else { return [] }
            return ["@_TLAVariantValue"]
        }
        guard let value = NestedValueMacro(enumeration) else { return [] }
        return [value.attribute]
    }

    /// Whether a process reaches a linked call in `method`. The model declares a service only for those calls, so a
    /// procedure no process reaches gets no witness, and Gate reports its call. `method` can belong to another syntax
    /// tree than `model`, so it is found by its name: a procedure has one definition.
    private static func awaitsReachedMember(_ method: FunctionDeclSyntax, in model: StructDeclSyntax) -> Bool {
        let receivers = Gate.processReceivers(in: model)
        return model.memberBlock.members.contains { item in
            guard let procedure = item.decl.as(FunctionDeclSyntax.self), procedure.name.text == method.name.text,
                  let body = procedure.body else { return false }
            return Gate.linkedAwaits(in: body).contains { call in call.receiver.map { receivers.contains($0.id) } ?? false }
        }
    }

    public static func expansion(
        of node: AttributeSyntax, providingMembersOf original: some DeclGroupSyntax,
        conformingTo _: [TypeSyntax], in host: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        try Gate.$linkedShared.withValue(LinkedDeclarations(linked).gateSourceTexts) {
            try expandMembers(of: node, declaration: original, includeSurface: true, in: host)
        }
    }

    /// Initializers and the methods that read each `@In` domain belong to the author's struct so
    /// `Self` and the names of stored properties resolve as they do where the author wrote them.
    private static func authoringMembers(
        of declaration: some DeclGroupSyntax, syntax: StructModelSyntax, compiled: MacroCompilation, ownPart: Bool,
        system: WiredSystemSyntax.System?
    ) throws -> [DeclSyntax] {
        guard let model = declaration.as(StructDeclSyntax.self) else { return [] }
        let initializers = try modelInitializers(model, system: system, syntax: syntax, projectsState: !ownPart && compiled.projectsState,
            positionType: !ownPart && compiled.carriesStorage ? syntax.refinementPositionType : nil,
            carriesStorage: compiled.carriesStorage)
        return initializers + operationInterface(syntax) + syntax.domainFunctions.map { DeclSyntax(stringLiteral: $0) }
    }

    package static func expandMembers(
        of node: AttributeSyntax, declaration original: some DeclGroupSyntax,
        includeSurface: Bool, in host: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        let declaration = try AuthoredSwiftSource.complete(original)
        let context: any MacroExpansionContext = original.hasMaximumNestingLevelOverflow
            ? RecoveredExpansionContext(base: host, original: original, reparsed: declaration) : host
        var checked: Gate.DeclarationResult?
        var system: WiredSystemSyntax.System?
        if SourceDeclarationTypes.attributeName(node) != "_TLAActionPayloads" {
            do { try ModelSourceCompiler.requireStructAuthoring(declaration) } catch let diagnostic as SourceParseDiagnostic {
                host.diagnose(parserDiagnostic(diagnostic, in: original))
                return []
            }
            if let model = declaration.as(StructDeclSyntax.self) {
                let nested = host.lexicalContext.contains { context in
                    guard let outer = context.as(StructDeclSyntax.self), outer.name.text != model.name.text else { return false }
                    // An outer model can use the author's own macro in place of @TLAModel.
                    return !outer.attributes.isEmpty
                }
                let result = Gate.check(declaration: model, nestedInModel: nested)
                result.diagnostics.forEach { context.diagnose($0) }
                guard result.diagnostics.isEmpty else { return [] }
                checked = result
                do { system = try WiredSystemSyntax.read(model, checked: result) } catch let diagnostic as SourceParseDiagnostic {
                    context.diagnose(parserDiagnostic(diagnostic, in: declaration))
                    return []
                }
            }
        }
        let members = try emitMembers(of: node, declaration: declaration, checked: checked, system: system,
            includeSurface: includeSurface, in: context)
        guard !members.isEmpty else { return [] }
        if let model = original.as(StructDeclSyntax.self), let token = InvariantQueryCollision.first(in: model, generated: members) {
            let message = "Rename '\(token.sourceIdentifierName)'. SwiftTLA generates this name for invariant queries."
            host.diagnose(Diagnostic(node: Syntax(token), message: ModelDiagnostic("invariant-query-collision", message: message)))
            return []
        }
        guard let model = declaration.as(StructDeclSyntax.self), let header = checked?.header else { return members }
        return members + outputGraph(of: model, header: header, system: system, judged: checked?.model != nil,
                                     mostSends: checked?.mostSends ?? [:], in: context)
    }

    /// Why the model is not checked alone: an action takes a value only its holder sends. `#check` of the model
    /// records this and checks nothing; a check of its holder covers it.
    /// The compiler's own reading decides, the same one that gives such a parameter no values to try, so the two never
    /// disagree, whatever the gate's reading of the one declaration found.
    private static func sentByHolder(_ compiled: MacroCompilation) -> DeclSyntax? {
        guard let sent = compiled.surface.authoredStruct?.sentByHolder, !sent.isEmpty else { return nil }
        let name = compiled.surface.typeName
        let list = sent.count == 1 ? sent[0] : sent.dropLast().joined(separator: ", ") + " and " + sent.last!
        let message = "\(name) takes values only its holder sends (\(list)), so it is checked inside the "
            + "model that holds it: check that model. To check \(name) alone, give each such parameter "
            + "the values to try with `@In(...)`."
        return """
            @_documentation(visibility: internal)
            public static var _swiftTLASentByHolder: SwiftTLA.TLAValue.StringLiteralType? { \(literal: message) }
            """
    }

    /// The model's `_swiftTLAOutputGraph`: what its actions and `@Outputs` methods say and call, with the line of each
    /// case of a method, so that a loop of owned members' outputs is refused at the author's line.
    private static func outputGraph(
        of model: StructDeclSyntax, header: Gate.ModelHeader, system: WiredSystemSyntax.System?, judged: Bool, mostSends counted: [String: [String: Int]],
        in context: some MacroExpansionContext
    ) -> [DeclSyntax] {
        let line = { (site: Syntax) -> (file: String, line: Int)? in
            guard let location = context.location(of: site, at: .afterLeadingTrivia, filePathMode: .fileID),
                  let file = location.file.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  let line = location.line.as(IntegerLiteralExprSyntax.self).flatMap({ Int($0.literal.text) })
            else { return nil }
            return (file, line)
        }
        let source = OwnedOutputGraphSyntax.declaration(of: model, header: header, system: system, line: line)
        // #fileID starts with the declaring Swift module, even when #check lives elsewhere.
        let file = line(Syntax(model))?.file ?? ""
        let key = "_record_" + (file.split(separator: "/").first.map(String.init) ?? "")
        var enclosing = context.lexicalContext.reversed().compactMap {
            $0.as(StructDeclSyntax.self)?.name.text ?? $0.as(EnumDeclSyntax.self)?.name.text
        }
        if enclosing.last == model.name.text { enclosing.removeLast() }
        let identity = Gate.Record(model, file: file, enclosing: enclosing)
        let record: DeclSyntax = """
            @_documentation(visibility: internal)
            public static var _swiftTLAGateRecorded: \(raw: nativeBoolTypeTokens.joined()) {
                SwiftTLAGateRecord().\(raw: key).contains(\(literal: identity.key))
            }
            """
        let symmetryKey = "_symmetry_" + (file.split(separator: "/").first.map(String.init) ?? "")
        let symmetry: DeclSyntax = """
            @_documentation(visibility: internal)
            public static var _swiftTLAValueSymmetry: SwiftTLA.ValueSymmetryRecord? {
                let records: [SwiftTLA.TLAValue.StringLiteralType: SwiftTLA.ValueSymmetryRecord] = SwiftTLAGateRecord().\(raw: symmetryKey)
                return records[\(literal: identity.key)]
            }
            """
        // The gate counts what each own step can send on each link from its carried body; the machines read that count.
        let mostSendsKey = "_mostSends_" + (file.split(separator: "/").first.map(String.init) ?? "")
        let sendsOnLinks = system.map { $0.members.contains(where: \.isLinked) || !$0.requirements.isEmpty } ?? false
        // A model the macro judged alone carries its own counts; any other has the plugin's, which it must have to build.
        let table = counted.sorted { $0.key < $1.key }.map { action, links in
            String(reflecting: action) + ": ["
                + (links.isEmpty ? ":" : links.sorted { $0.key < $1.key }.map { "\(String(reflecting: $0.key)): \($0.value)" }
                    .joined(separator: ", ")) + "]"
        }.joined(separator: ", ")
        // A model no read judged has no record outside the test targets' `KnownGateGaps`, which lists it; there it takes
        // the compiler's stand-in count. Anywhere else it has no count, and its first step stops (`_gateMostSends`).
        let gapsKey = "_knownGateGaps_" + (file.split(separator: "/").first.map(String.init) ?? "")
        let standIn = system.map { SwiftBackend.standInMostSends($0, host: model) } ?? "[:]"
        let mostSendsBody = judged
            ? "[" + (table.isEmpty ? ":" : table) + "]"
            : """
            let records: [Swift.String: [Swift.String: [Swift.String: Swift.Int]]] = SwiftTLAGateRecord().\(mostSendsKey)
            if let counted = records[\(String(reflecting: identity.key))] { return counted }
            let gaps: [Swift.String] = SwiftTLAGateRecord().\(gapsKey)
            return gaps.contains(\(String(reflecting: identity.name.replacingOccurrences(of: ".", with: "_")))) ? \(standIn) : [:]
            """
        let mostSends: [DeclSyntax] = sendsOnLinks ? ["""
            @_documentation(visibility: internal)
            public static var _swiftTLAMostSends: [Swift.String: [Swift.String: Swift.Int]] {
                \(raw: mostSendsBody)
            }
            """] : []
        let witness: DeclSyntax = """
            @_documentation(visibility: internal)
            public static var _swiftTLADeclaration: (name: SwiftTLA.TLAValue.StringLiteralType, digest: SwiftTLA.TLAValue.StringLiteralType)? {
                (\(literal: identity.name), \(literal: identity.digest))
            }
            """
        // The macro read this model alone and could not judge it, so its rules (every refusal before the first write
        // among them) are the plugin's to apply: the plugin's record declares `_judged_<module>_<model>` for each model
        // it accepted, and without it the target does not build. The runtime cannot run the plugin; its machines are
        // generated from the engine models' target, which does.
        let module = file.split(separator: "/").first.map(String.init) ?? ""
        guard !judged, module != "SwiftTLA" else { return [DeclSyntax(stringLiteral: source), record, symmetry, witness] + mostSends }
        let judgement: DeclSyntax = """
            @_documentation(visibility: internal)
            public static var _swiftTLANeedsTheSwiftTLAGatePlugin: \(raw: nativeBoolTypeTokens.joined()) {
                SwiftTLAGateRecord.\(raw: Gate.Record.judgedName(module: module, model: identity.name))
            }
            """
        return [DeclSyntax(stringLiteral: source), record, symmetry, witness, judgement] + mostSends
    }

    private static func emitMembers(
        of node: AttributeSyntax, declaration: some DeclGroupSyntax, checked: Gate.DeclarationResult?,
        system: WiredSystemSyntax.System?, includeSurface: Bool, in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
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
        if let system, let host = declaration.as(StructDeclSyntax.self) {
            do {
                let sites = Dictionary(uniqueKeysWithValues: system.handlers.compactMap { handler -> (String, String)? in
                    let method = handler.declaration
                    return location(from: method, through: method, in: context).map { (handler.memberHandle, $0) }
                })
                try refuseMemberOutputReads(host, system: system)
                guard let own = system.own else {
                    let members = try linkedStorage(system) + holdsNoServiceCalls(system) + services(of: host, system: system)
                        + SwiftBackend.systemMembers(system, host: host, model: checked?.model,
                        own: nil, sites: sites) + modelInitializers(host, system: system)
                    return identified(members, model: host, system: system,
                        effects: checked?.header?.output.map { $0.name + "Requests" }, dependencies: [:])
                }
                // Blanking the members preserves offsets but creates a new syntax tree.
                let ownContext = RecoveredExpansionContext(base: context, original: declaration, reparsed: own.view)
                return try compiledMembers(model: own.view, declaration: declaration,
                    includeSurface: includeSurface, ownPart: true, system: system,
                    checked: checked?.forOwnPart(own.view, memberSteps: own.memberSteps), in: ownContext) { model in
                    try linkedStorage(system) + holdsNoServiceCalls(system) + services(of: host, system: system)
                        + SwiftBackend.systemMembers(system, host: host, model: checked?.model, own: model, sites: sites)
                        + serviceInterfaces(system, for: checked?.witnessServices ?? [])
                }
            } catch let diagnostic as SourceParseDiagnostic {
                context.diagnose(parserDiagnostic(diagnostic, in: declaration))
                return []
            }
        }
        return try compiledMembers(model: declaration, declaration: declaration, includeSurface: includeSurface, checked: checked,
            in: context) { compiled in
            // The one model protocol's members, when the extension macro gives the conformance for the same answer.
            let linked = compiled.surface.emitsValueStep ? checked.flatMap {
                singleLinkedMembers(of: declaration, checked: $0, compiled: compiled)
            } : nil
            // A holder that owns the model counts its actions' outputs, whether or not the model is a `_LinkedModel`.
            let counts = linked == nil ? (checked.map { mostOutputs(of: declaration, checked: $0) } ?? []) : []
            return try SwiftBackend.members(for: compiled) + (linked ?? counts).map { DeclSyntax(stringLiteral: $0) }
        }
    }

    /// Refuses a claim of a model with members that reads a member's `lastOutputs` (`lamp.lastOutputs`), as the gate
    /// does: a holder keeps no member's outputs, so the claim would read an empty list in every state.
    private static func refuseMemberOutputReads(_ host: StructDeclSyntax, system: WiredSystemSyntax.System) throws {
        let handles = Set(system.members.map(\.handle))
        for token in host.memberBlock.tokens(viewMode: .sourceAccurate) where token.text == "lastOutputs" {
            guard let access = token.parent?.parent?.as(MemberAccessExprSyntax.self),
                  let base = access.base?.as(DeclReferenceExprSyntax.self), handles.contains(base.baseName.text)
            else { continue }
            throw SourceParseDiagnostic(message: "A model with members keeps no member's outputs, so a claim cannot read "
                + "`\(base.baseName.text).lastOutputs`. Check that claim on `\(base.baseName.text)`'s model on its own.",
                source: access)
        }
    }

    /// Names each member's model's `_SwiftTLAHoldable`, so that Swift refuses, at the holder, a member it cannot hold yet,
    /// such as one that makes service calls or reads `lastOutputs` in a claim: that model declares it unavailable, with
    /// the reason.
    private static func holdsNoServiceCalls(_ system: WiredSystemSyntax.System) -> [DeclSyntax] {
        var seen: Set<String> = []
        let models = system.members.map(\.typeName).filter { seen.insert($0).inserted }
        guard !models.isEmpty else { return [] }
        let calls = models.map { "    _ = \($0)._SwiftTLAHoldable.self\n" }.joined()
        return ["private static func _swiftTLAMembersMakeNoServiceCalls() {\n\(raw: calls)}"]
    }

    /// The services a model with members asks: its own `@Service` properties' protocols and each member's `Services`.
    /// The app's one gateway conforms to it, and every member's requests go to that gateway.
    private static func services(of host: StructDeclSyntax, system: WiredSystemSyntax.System) -> [DeclSyntax] {
        var seen: Set<String> = []
        let own = Gate.ServiceProperty.all(in: host).map(\.requirement)
        let needs = (own + system.members.map { "\($0.typeName).Services" }).filter { seen.insert($0).inserted }
        // The model's own access, as its other generated types have: a `package` holder's machine names it.
        let access = host.modifiers.first { ["public", "package"].contains($0.name.text) }.map { $0.name.text + " " } ?? ""
        return ["""
            /// The services this model and its members send requests to. The app's gateway conforms to it, and Swift
            /// refuses a gateway that leaves out a request.
            \(raw: access)typealias Services = \(raw: (needs + ["Sendable"]).joined(separator: " & "))
            """]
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
        model: some DeclGroupSyntax, declaration: some DeclGroupSyntax, includeSurface: Bool,
        ownPart: Bool = false, system: WiredSystemSyntax.System? = nil, checked: Gate.DeclarationResult? = nil,
        in context: any MacroExpansionContext,
        emit: (MacroCompilation) throws -> [DeclSyntax]
    ) throws -> [DeclSyntax] {
        do {
            let (compiled, syntax, declarations) = try ModelSourceCompiler.parseForExpansion(model, linked: linked,
                armLocation: { location(from: $0, through: $1, in: context) },
                invariantLocation: { location(from: $0, through: $0, in: context) }, ownPart: ownPart, checked: checked)
            let surface = includeSurface ? try structModelDeclarations(declarations, for: compiled, ownPart: ownPart) : []
            let authoring = try authoringMembers(of: declaration, syntax: syntax, compiled: compiled, ownPart: ownPart, system: system)
            let members = try emit(compiled) + authoring + (try SwiftBackend.answerMembers(for: compiled))
                + (sentByHolder(compiled).map { [$0] } ?? [])
            guard let source = declaration.as(StructDeclSyntax.self), let dependencies = compiled.surface.implementationDependencies,
                  checked?.model != nil || system != nil || compiled.surface.effectsType != nil || !dependencies.isEmpty
            else { return surface + members }
            // The engine host emits the surface separately. Hash the same declaration
            // inputs in both hosts without invoking either generator a second time.
            return surface + identified(members, model: source, system: system, declarations: declarations,
                effects: compiled.surface.effectsType, dependencies: dependencies)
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
    /// The engine generator expands State, Configuration and Action separately
    /// so their macros run before the machine is inserted.
    static func structModelDeclarations(_ declaration: some DeclGroupSyntax) throws -> [DeclSyntax] {
        // A model with members declares the types of its own part: the struct without its members.
        guard let model = declaration.as(StructDeclSyntax.self) else { throw ModelMacroError.invalidHost }
        let view: StructDeclSyntax
        var checked = Gate.check(declaration: model)
        let ownPart = checked.header?.isSystem ?? Gate.hasMembers(model)
        if ownPart {
            guard let own = try WiredSystemSyntax.read(model, checked: checked)?.own else { return [] }
            view = own.view
            checked = try checked.forOwnPart(view, memberSteps: own.memberSteps) ?? Gate.check(declaration: view)
        } else {
            view = model
        }
        let (compiled, _, declarations) = try ModelSourceCompiler.parseForExpansion(view, linked: linked, ownPart: ownPart, checked: checked)
        return try structModelDeclarations(declarations, for: compiled, ownPart: ownPart)
    }

    private static func structModelDeclarations(
        _ declarations: [DeclSyntax], for model: MacroCompilation, ownPart: Bool
    ) throws -> [DeclSyntax] {
        try declarations.compactMap { generated in
            // The system declares Configuration once. Its process consumes the same type.
            if ownPart, let record = generated.as(StructDeclSyntax.self),
               record.name.text == model.surface.authoredHeader?.configuration { return nil }
            if generated.is(FunctionDeclSyntax.self) {
                return GeneratedProcessWords(viewMode: .sourceAccurate).rewrite(generated).as(DeclSyntax.self) ?? generated
            }
            guard let attribute = generatedAttribute(for: generated, in: model) else { return generated }
            var declaration = generated
            if !ownPart, var state = generated.as(StructDeclSyntax.self), state.name.text == model.surface.authoredHeader?.state {
                for query in try model.stateQueries() {
                    state.memberBlock.members.append(MemberBlockItemSyntax(decl: query.with(\.leadingTrivia, .newline)))
                }
                declaration = DeclSyntax(state)
            }
            return DeclSyntax(stringLiteral: attribute.trimmedDescription + " " + declaration.trimmedDescription)
        }
    }

    private static func generatedAttribute(for member: DeclSyntax, in model: MacroCompilation) -> AttributeSyntax? {
        guard let header = model.surface.authoredHeader else { return nil }
        // A generated Action has cases and selectors. The model declares the
        // payload types alongside it, so they receive their own member attributes.
        if let action = member.as(EnumDeclSyntax.self), header.actions == action.name.text {
            let identity = model.authoredActionIdentityPayloads
            let declaredCases = Set(action.memberBlock.members.compactMap { $0.decl.as(EnumCaseDeclSyntax.self) }
                .flatMap { $0.elements.map { $0.name.sourceIdentifierName } })
            let implicitTerminal = model.terminalActionName.flatMap { name in
                declaredCases.contains(name) ? nil : name
            }
            if implicitTerminal != nil || !identity.isEmpty
                || !SourceDeclarationTypes.actionLabelCases(in: action).isEmpty {
                var arguments: [String] = []
                if !identity.isEmpty {
                    let entries = identity.map { "\(String(reflecting: $0.name)): \($0.positions)" }
                    arguments.append("formalIdentityPayloads: [\(entries.joined(separator: ", "))]")
                }
                if let implicitTerminal {
                    arguments.append("implicitTerminal: \(String(reflecting: implicitTerminal))")
                }
                return AttributeSyntax(stringLiteral: "@_TLAActionPayloads(\(arguments.joined(separator: ", ")))")
            }
        }
        if let record = member.as(StructDeclSyntax.self) {
            if record.name.text == header.configuration {
                let owner = model.surface.typeName + (header.state != nil ? ".Machine" : "")
                let fields = model.authoredConfigurationIdentityFields
                let names = fields.map { String(reflecting: $0) }.joined(separator: ", ")
                let identity = fields.isEmpty ? "" : ", formalIdentityFields: [\(names)]"
                return AttributeSyntax(stringLiteral: "@_TLAConfiguration(\(owner).self\(identity))")
            }
            if record.name.text == header.state {
                // Swift checks nested macro arguments before expanding the peer that supplies the effect family.
                // The State macro emits the family name as a typealias so Swift checks it with the other declarations.
                var arguments = header.effects.map { ["effectsType: " + String(reflecting: $0 + "Requests")] } ?? []
                let fields = model.authoredStateIdentityFields
                if !fields.isEmpty {
                    let names = fields.map { String(reflecting: $0) }.joined(separator: ", ")
                    arguments.append("formalIdentityFields: [\(names)]")
                }
                let names = model.authoredStateFormalNames
                if !names.isEmpty {
                    let entries = names.map { "\(String(reflecting: $0.field)): \(String(reflecting: $0.formal))" }
                    arguments.append("formalNames: [\(entries.joined(separator: ", "))]")
                }
                let suffix = arguments.isEmpty ? "" : "(\(arguments.joined(separator: ", ")))"
                return AttributeSyntax(stringLiteral: "@_TLAState" + suffix)
            }
        }
        return nil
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
        message: ModelDiagnostic("model-compilation-failure", message: plainMessage(diagnostic))
    )
}

/// A compilation diagnostic as one or two plain sentences: what is wrong, then what to write, when that says more than
/// the library's general advice.
private func plainMessage(_ diagnostic: CompilationDiagnostic) -> String {
    let sentence = { (text: String) in text.hasSuffix(".") ? text : text + "." }
    let general = "Use a concrete typed value and an operation supported by native machine generation."
    let actual = diagnostic.actual.prefix(1).uppercased() + diagnostic.actual.dropFirst()
    guard diagnostic.nextSafeAction != general, !diagnostic.nextSafeAction.isEmpty else { return sentence(actual) }
    return sentence(actual) + " " + sentence(diagnostic.nextSafeAction)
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
        try Gate.$linkedShared.withValue(LinkedDeclarations(linked).gateSourceTexts) {
            guard let declaration = try? AuthoredSwiftSource.complete(original),
                  (try? ModelSourceCompiler.requireStructAuthoring(declaration)) != nil else { return [] }
            let systemMember = protocols.contains { $0.trimmedDescription.split(separator: ".").last == "SystemMemberModel" }
            let assumptionModel = protocols.contains { $0.trimmedDescription.split(separator: ".").last == "AssumptionModel" }
            let says = protocols.contains { $0.trimmedDescription.split(separator: ".").last == "_SaysOutputs" }
            let linked = protocols.contains { $0.trimmedDescription.split(separator: ".").last == "_LinkedModel" }
            let executable = protocols.contains { $0.trimmedDescription.split(separator: ".").last == "Model" }
            let extensions = try expandModelExtensions(attachedTo: declaration, providingExtensionsOf: type,
                conforming: !protocols.isEmpty, systemMember: systemMember, linkedModel: linked, executable: executable,
                assumptionModel: assumptionModel)
            // What a model with an `@Outputs` enum says is stored on it (`_swiftTLAOutputs`).
            guard says, declaresOutputs(declaration) else { return extensions }
            return extensions + [try ExtensionDeclSyntax("extension \(type): SwiftTLA._SaysOutputs {}")]
        }
    }

    /// The model's conformance, when `conforming` (Swift asks for none the type already has), and the initializer the
    /// machine loads a state into the author's struct with. `systemMember` says that the macro declares the conformance
    /// `SystemMemberModel`, which a model that a system can hold then gets: a macro of a plugin that does not declare
    /// it gives none. `assumptionModel` says the same of `AssumptionModel`, which an assumption-only model gets.
    package static func expandModelExtensions(
        attachedTo declaration: some DeclGroupSyntax, providingExtensionsOf type: some TypeSyntaxProtocol,
        conforming: Bool = true, systemMember: Bool = false, linkedModel: Bool = false,
        executable: Bool = false, assumptionModel: Bool = false
    ) throws -> [ExtensionDeclSyntax] {
        // A wired model is a member of other models: its machine is its `Interleaving`. Its own part's machine loads
        // the author's struct like a model's of `@Action` steps.
        if Gate.hasMembers(declaration) {
            var extensions = systemMember ? [try ExtensionDeclSyntax("extension \(type): SwiftTLA.SystemMemberModel {}")] : []
            let system = try? WiredSystemSyntax.read(declaration)
            // The member macro writes both protocols' members for the same answer (`SwiftBackend.linkedModelSource`).
            if linkedModel, system?.holdsOnlyOwned == true {
                extensions.append(try ExtensionDeclSyntax("extension \(type): SwiftTLA._LinkedModel, SwiftTLA._LinkedComposable {}"))
            }
            if executable, system?.holdsOnlyOwned == true {
                extensions.append(try ExtensionDeclSyntax("extension \(type): SwiftTLA.Model, SwiftTLA._HeldFields {}"))
            }
            // The member macro writes both protocols' members for the same answer (`SwiftBackend.linkedHolderSource`).
            if linkedModel, system?.holdsOnlyLinked == true {
                extensions.append(try ExtensionDeclSyntax(
                    "extension \(type): SwiftTLA._LinkedModel, SwiftTLA._LinkedComposable, SwiftTLA._HeldFields {}"))
            }
            if executable, let system, !system.holdsOnlyOwned, !system.holdsOnlyLinked {
                extensions.append(try ExtensionDeclSyntax("extension \(type): SwiftTLA._HeldFields {}"))
            }
            // A system with a configuration is built at each state with its configuration and its members, without
            // running the author's init, which builds the members from the start.
            if let system, system.loadsWholeSystem {
                func name(_ identifier: String) -> String { "`" + identifier + "`" }
                let parameters = ["_swiftTLASystemLoading _swiftTLAConfiguration: Configuration"]
                    + (system.own == nil ? [] : ["_state _swiftTLAState: State"])
                    + system.members.enumerated().map { index, member in
                        let wrapper = member.isCopies ? "LinkedCopies" : "LinkedDoor"
                        let owned = member.isCopies ? "[MemberID<\(member.typeName)>: \(member.typeName)]" : member.typeName
                        let stored = member.isLinked ? "SwiftTLA.\(wrapper)<\(member.typeName)>" : owned
                        return "\(member.handle) _swiftTLAMember\(index): \(stored)"
                    }
                let state = system.own.map { Gate.NativeStorage($0.view, checked: Gate.check(declaration: $0.view)).state } ?? []
                let assignments = state.map { "self.\(name($0)) = _swiftTLAState.\(name($0))" }
                    + system.configuration.map { "self.\(name($0.name)) = _swiftTLAConfiguration.\(name($0.name))" }
                    // A member's property stores the member in `_name`, which an initializer in an extension sets.
                    + system.members.enumerated().map { "self.\(name("_" + $1.handle)) = _swiftTLAMember\($0)" }
                extensions.append(try loadingExtension(of: type, members: [
                    "fileprivate init(\(parameters.joined(separator: ", "))) {\n\(assignments.joined(separator: "\n"))\n}"
                ]))
            }
            if let system, let own = system.own {
                // The own machine loads its state and settings for its turns and its input domains. The members it
                // does not hold keep stand-ins until the system loads the whole model.
                let loading = loadingInitializer(Gate.NativeStorage(own.view, checked: Gate.check(declaration: own.view)),
                                                 members: system.members)
                extensions.append(try loadingExtension(of: type, members: [loading]))
            }
            return extensions
        }
        // A conformance and a loader depend only on the authored fields, settings and
        // process. This callback does not have to lower the action bodies again.
        guard let model = declaration.as(StructDeclSyntax.self) else { return [] }
        let checked = Gate.check(declaration: model)
        guard checked.diagnostics.isEmpty else { return [] }
        let storage = Gate.NativeStorage(model, checked: checked)
        guard storage.hasMachine else { return try assumptionExtensions(of: model, type: type, conforming: assumptionModel) }
        var extensions = [try loadingExtension(of: type, members: [loadingInitializer(storage)])]
        // The member macro writes the protocol's members for the same answer (`singleLinkedMembers`).
        if linkedModel || executable, ModelSourceCompiler.supportsValueStep(model, checked: checked) {
            if linkedModel {
                extensions.append(try ExtensionDeclSyntax("extension \(type): SwiftTLA._LinkedModel, SwiftTLA._LinkedComposable {}"))
            }
            if executable {
                extensions.append(try ExtensionDeclSyntax("extension \(type): SwiftTLA.Model, SwiftTLA._HeldFields {}"))
            }
        }
        guard conforming else { return extensions }
        let member = systemMember && !ModelSourceCompiler.isParameterlessRefinementTarget(model) ? ", SwiftTLA.SystemMemberModel" : ""
        return [try ExtensionDeclSyntax("extension \(type): SwiftTLA.ModelDefinition\(raw: member) {}")] + extensions
    }

    /// The most outputs each action of a model without members makes, for a holder that calls it on this model as its
    /// owned member (`LinkedSendCount`): each output goes to the holder's method, inside the same step.
    static func mostOutputs(of model: some DeclGroupSyntax, checked _: Gate.DeclarationResult) -> [String] {
        // Counted from the source as a holder counts its own (`LinkedSendCount`), so a model the gate reads only with
        // the rest of its module still has its counts.
        guard !Gate.hasMembers(model), let model = model.as(StructDeclSyntax.self) else { return [] }
        let count = LinkedSendCount(links: [], in: model)
        return model.memberBlock.members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
            .filter { function in
                function.attributes.contains { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "Action" }
            }
            .map { action -> String in
                let name = String(action.name.text.filter { $0 != "`" })
                let most = count.most(in: action)[0].description
                return "public static var _swiftTLAMostOutputs_\(name): SwiftTLA.TLAValue.IntegerLiteralType { \(most) }"
            }
    }

    /// The one model protocol (`_LinkedModel`) on a model without members: its inputs are its machine's actions, its
    /// turns its process turns, numbered as the machine numbers them (`_heldTurns`), and what it says is its own
    /// `@Outputs` enum, all on its one link, to its holder. Each step is the author's method on the struct, as the one
    /// runtime takes it (`_heldTake`, `_heldApply`). The most each step says is the gate's count of its sends
    /// (`Stmt.mostMessages`). An awaiting caller receives an action's result through `_answer`.
    static func singleLinkedMembers(of model: some DeclGroupSyntax, checked: Gate.DeclarationResult, compiled: MacroCompilation) -> [String]? {
        guard let formal = checked.model else { return nil }
        func most(_ action: Model.Action) -> Int { Stmt.mostMessages(in: action.body).values.reduce(0, +) }
        // The machine keeps its process's position as `pc`; the export names it as the gate does.
        let positionName = formal.processes.first.map { process in
            let field = formal.fields[process.position.index].name
            return ", position: " + String(reflecting: field.tla ?? field.unescapedSwift)
        } ?? ""
        let kept = formal.processes.first?.plan?.locals.isEmpty == false ? ", locals: Machine._embeddedLocals" : ""
        let turns = checked.processes.flatMap(\.steps).map { formal.actions[$0] }
        let families = checked.processes.contains { $0.family != nil }
        let site = families ? "_turn.site" : "_turn"
        let stepNames = Set(turns.map(\.name.unescapedSwift))
        let inputs = formal.actions.filter { !stepNames.contains($0.name.unescapedSwift) }
        let inputSends = inputs.map { "if case .`\($0.name.unescapedSwift)` = _input { return SwiftTLA.LinkSlots([\(most($0))]) }" }
        let mostOutputs = Self.mostOutputs(of: model, checked: checked)
        let saidByAction = inputs.map { "case \(String(reflecting: $0.name.unescapedSwift)): \(most($0))" }
        let turnSends = turns.enumerated().map { "case \($0.offset + 1): SwiftTLA.LinkSlots([\(most($0.element))])" }
        // A procedure's machine case carries its scope, even when its exported label is just the step name.
        let turnActions = compiled.insideTurnActions.enumerated().map { turn in
            "case \(turn.offset + 1): .\(turn.element.swiftIdentifier)"
        }
        let turnNames = turns.enumerated().map { turn in
            "case \(turn.offset + 1): \(String(reflecting: turn.element.name.tla ?? turn.element.name.unescapedSwift))"
        }
        let says = declaresOutputs(model)
        let storage = model.as(StructDeclSyntax.self).map { Gate.NativeStorage($0, checked: checked) }
        let answers = SwiftBackend.authorAnswers(
            of: model, positions: storage?.positions.map { ($0.storage, $0.family != nil) } ?? [])
        let said = says ? """
            public var _said: [_Said] {
                get { _swiftTLAOutputs._said }
                set { _swiftTLAOutputs._said = newValue }
            }
            """ : """
            public var _said: [_Said] {
                get { [] }
                // A model without an `@Outputs` enum says nothing.
                set {}
            }
            """
        let inputPatterns = Dictionary(uniqueKeysWithValues: inputs.map { ($0.name.unescapedSwift, ".`\($0.name.unescapedSwift)`") })
        let flag = nativeBoolTypeTokens.joined()
        var members: [String] = mostOutputs
        if says, !model.memberBlock.members.contains(where: { $0.decl.as(EnumDeclSyntax.self)?.name.text == "Output" }) {
            members.append("public typealias Output = _Said")
        }
        members += [
            "public typealias _Input = Machine.Action",
            families ? "public typealias _Turn = SwiftTLA._BoundTurn<Machine.Action>"
                : "public typealias _Turn = SwiftTLA.TLAValue.IntegerLiteralType",
            "public typealias _Said = \(says ? "_Outputs.Output" : "SwiftTLA._NoOutput")",
            "public static var _strong: SwiftTLA.TLAValue.BooleanLiteralType { false }",
            said,
            "public static var _fixedTurns: [_Turn]? { \(families ? "nil" : "Machine._heldTurns") }",
            """
            public func _turns<_E: Error>(_ _visit: (_Turn) throws(_E) -> Void) throws(_E) {
                for _turn in \(families ? "Machine._boundTurns(on: self)" : "Machine._heldTurns") { try _visit(_turn) }
            }
            """,
            """
            public static func _sends(_ _turn: _Turn) -> SwiftTLA.LinkSlots {
                switch \(site) {
                \((turnSends + ["default: SwiftTLA.LinkSlots([0])"]).joined(separator: "\n"))
                }
            }
            """,
            """
            public static func _sends(_ _input: _Input) -> SwiftTLA.LinkSlots {
                \(inputSends.joined(separator: "\n"))
                return SwiftTLA.LinkSlots([0])
            }
            """,
            "public static func _port(_ _said: _Said) -> SwiftTLA.TLAValue.IntegerLiteralType { \(says ? "0" : "") }",
            // What a holder that calls an action of it in place counts for the call (`_ownedSaid`).
            """
            public static func _mostSaid(byAction _name: SwiftTLA.TLAValue.StringLiteralType) -> SwiftTLA.TLAValue.IntegerLiteralType? {
                switch _name {
                \((saidByAction + ["default: nil"]).joined(separator: "\n"))
                }
            }
            """,
            """
            public mutating func _take(_ _turn: _Turn) -> SwiftTLA.TLAValue.BooleanLiteralType {
                SwiftTLA._stepInPlace { try _take(_turn, includeStutters: false) } == true
            }
            """,
            """
            public mutating func _take(_ _turn: _Turn, includeStutters _includeStutters: \(flag)) throws -> \(flag) {
                try Machine._heldTake(_turn, on: &self, includeStutters: _includeStutters)
            }
            """,
            """
            public mutating func _apply(_ _input: _Input) -> SwiftTLA.TLAValue.BooleanLiteralType {
                _apply(_input, admitted: false)
            }
            """,
            """
            public mutating func _apply(_ _input: _Input, admitted _admitted: \(flag)) -> \(flag) {
                Machine._heldApply(_input, on: &self, admitted: _admitted)
            }
            """,
            // What the checker reads to compose the model (`_LinkedComposable`): the struct is the state.
            """
            public static func _heldFields<_Visitor: SwiftTLA._HeldFieldVisitor>(
                _ _left: Self, _ _right: Self, into _visitor: inout _Visitor
            ) throws {
                try Machine._heldFields(_left, _right, into: &_visitor)
            }
            """,
            "public var _linkedKey: SwiftTLA._LinkedKey { SwiftTLA._LinkedKey(self.structuralIdentity) }",
            """
            public var _linkedFormal: SwiftTLA.TLAValue {
                SwiftTLA._LinkedFormal.record(try? SwiftTLA._heldFormal(Machine.self, self)\(positionName)\(kept))
            }
            """,
            "public static func _linkedKey(_ _input: _Input) -> SwiftTLA._LinkedKey { SwiftTLA._LinkedKey(_input) }",
            """
            public static func _linkedFormal(_ _input: _Input) -> SwiftTLA.TLAValue {
                SwiftTLA._LinkedFormal.message(try? Machine._systemFormalCall(for: _input), labels: Machine._systemFormalLabels(for: _input))
            }
            """,
            """
            public static func _linkedName(_ _input: _Input) -> SwiftTLA.TLAValue.StringLiteralType {
                (try? Machine._systemFormalCall(for: _input).name) ?? "\\(_input)"
            }
            """,
            families ? "public static func _ownedAction(_ _turn: _Turn) -> Machine.Action? { _turn.action }" : """
            public static func _ownedAction(_ _turn: _Turn) -> Machine.Action? {
                switch _turn {
                \((turnActions + ["default: nil"]).joined(separator: "\n"))
                }
            }
            """,
            """
            public static func _linkedName(_ _turn: _Turn) -> SwiftTLA.TLAValue.StringLiteralType {
                switch \(site) {
                \((turnNames + ["default: \"\\(_turn)\""]).joined(separator: "\n"))
                }
            }
            """,
            "public func _compose(_ _wiring: inout SwiftTLA._LinkWiring<Self>) {}"
        ]
        members.append("""
            public func _visitLinkedInputs(_ _visit: (_Input) -> ()) throws {
                \(inputs.isEmpty ? "" : """
                try Machine._visitActionCandidates(model: .success(self)) { _candidate in
                    if Machine._isInput(_candidate) { _visit(_candidate) }
                }
                """)
            }
            """)
        members += answers
        members += SwiftBackend.linkedFairness(of: formal, processes: checked.processes, inputs: inputPatterns)
        members += [
            // How a holder hands this model its messages and takes its outputs (`_LinkWiring.link`).
            "public static func _linkedInput(_ _action: Machine.Action) -> _Input { _action }"
        ]
        return members + (says ? [
            // Its outputs are what it says: the author names the `@Outputs` enum.
            "public static func _linkedOutput(_ _said: _Said) -> _Said? { _said }",
            """
            public static func _linkedOutputFormal(_ _output: _Said) -> SwiftTLA.TLAValue {
                SwiftTLA._LinkedFormal.message(_Outputs._observation(_output))
            }
            """
        ] : [
            "public static func _linkedOutput(_ _said: _Said) -> SwiftTLA._NoOutput? {}",
            "public static func _linkedOutputFormal(_ _output: SwiftTLA._NoOutput) -> SwiftTLA.TLAValue {}"
        ])
    }

    /// Whether the model declares its own `@Outputs` enum.
    private static func declaresOutputs(_ declaration: some DeclGroupSyntax) -> Bool {
        declaration.memberBlock.members.contains { member in
            member.decl.as(EnumDeclSyntax.self)?.attributes.contains {
                $0.as(AttributeSyntax.self).map(SourceDeclarationTypes.attributeName) == "Outputs"
            } == true
        }
    }

    /// An assumption-only model: its conformance, and the initializer its check loads the author's struct with from a
    /// configuration, setting each field from the generated configuration without running the author's `init`.
    private static func assumptionExtensions(
        of model: StructDeclSyntax, type: some TypeSyntaxProtocol, conforming: Bool
    ) throws -> [ExtensionDeclSyntax] {
        let assumption = Gate.CheckingRole.assumption.rawValue
        let assumes = model.memberBlock.members.contains { member in
            member.decl.as(VariableDeclSyntax.self)?.attributes.contains {
                $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription.split(separator: ".").last.map(String.init) == assumption
            } == true
        }
        guard assumes else { return [] }
        let settings = model.memberBlock.members.compactMap(Gate.StoredProperty.init).filter(\.setting)
        let assignments = settings.map { "self.`\($0.name)` = try SwiftTLA._assumedSetting(_swiftTLAConfiguration.`\($0.name)`)" }
        let loader = settings.isEmpty
            ? "fileprivate init(_swiftTLAAssuming _: Void) {}"
            : "fileprivate init(_swiftTLAAssuming _swiftTLAConfiguration: Configuration) throws {\n"
                + assignments.joined(separator: "\n") + "\n}"
        let conformance = conforming ? [try ExtensionDeclSyntax("extension \(type): SwiftTLA.AssumptionModel {}")] : []
        return conformance + [try loadingExtension(of: type, members: [loader])]
    }

    /// The extension of the author's struct with the loading initializer and the methods that return each `@In` domain.
    private static func loadingExtension(of type: some TypeSyntaxProtocol, members: [String]) throws -> ExtensionDeclSyntax {
        try ExtensionDeclSyntax("extension \(type) {\n\(raw: members.joined(separator: "\n"))\n}")
    }
}
