import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros
import SwiftDiagnostics
import SwiftTLADeclarationExpansion
import SwiftTLA
import SwiftTLACompilerSupport
import SwiftTLACompiler
import enum SwiftTLAGateCore.Gate
import enum SwiftTLAGateCore.InPlaceStepSyntax
import struct SwiftTLACheckedModel.Model
import enum SwiftTLACheckedModel.Stmt

/// Shared by the compiler plugin and the engine generator. Both receive client
/// declarations from the checked target and use the same standard library.
public protocol ModelExpansion: MemberMacro, MemberAttributeMacro, ExtensionMacro {}

extension ModelExpansion {
    public static func expansion(
        of node: AttributeSyntax,
        attachedTo original: some DeclGroupSyntax,
        providingAttributesFor member: some DeclSyntaxProtocol,
        in context: some MacroExpansionContext
    ) throws -> [AttributeSyntax] {
        if member.is(VariableDeclSyntax.self) {
            guard SourceDeclarationTypes.attributeName(node) != "_TLAActionPayloads",
                  let field = Gate.StoredProperty(MemberBlockItemSyntax(decl: member)),
                  field.binding.initializer != nil,
                  !field.isMember else { return [] }
            return ["@_TLAStateField"]
        }
        guard member.is(StructDeclSyntax.self) || member.is(EnumDeclSyntax.self) || member.is(InitializerDeclSyntax.self)
            || member.is(FunctionDeclSyntax.self) else { return [] }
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
        if let function = member.as(FunctionDeclSyntax.self),
           let attempt = AttemptMethods.attribute(for: function, in: declaration) {
            return [attempt]
        }
        if let initializer = member.as(InitializerDeclSyntax.self) {
            let stored = declaration.memberBlock.members.compactMap(Gate.StoredProperty.init)
            let inputs = StartArguments(stored, initializer: initializer).labels
            let names = inputs.isEmpty ? stored.filter { $0.binding.initializer != nil }.map {
                String(reflecting: $0.name) + ": " + String(reflecting: $0.backingName)
            } : []
            if !names.isEmpty || !inputs.isEmpty {
                let storage = names.isEmpty ? ":" : names.joined(separator: ", ")
                return ["@_TLAStartMembers([\(raw: storage)], selecting: \(literal: inputs))"]
            }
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
            guard Gate.supportsNestedRecords(declaration) else { return [] }
            // Listing conditional inherited conformances on the ordinary macro
            // prevents Swift synthesizing Equatable for an authored Hashable.
            if let owner = declaration.as(StructDeclSyntax.self),
               !ReceiverValueRequirements(record, owner: owner).projections.isEmpty {
                return ["@_TLAReceiverRecordValue"]
            }
            return ["@_TLARecordValue"]
        }
        guard let enumeration = member.as(EnumDeclSyntax.self),
              enumeration.name.text != StructModelSyntax.actionTypeName else { return [] }
        let outputs = enumeration.attributes.contains(where: {
            guard let attribute = $0.as(AttributeSyntax.self) else { return false }
            return SourceDeclarationTypes.attributeName(attribute) == "Outputs" && attribute.arguments == nil
        })
        if SourceDeclarationTypes.isPayloadEnum(enumeration) {
            let inherited = SourceDeclarationTypes.inheritedTypeNames(in: enumeration.inheritanceClause)
            guard enumeration.genericParameterClause == nil, !inherited.contains("TLAValueType") else { return [] }
            guard !outputs else { return [] }
            if let owner = declaration.as(StructDeclSyntax.self),
               !ReceiverValueRequirements(enumeration, owner: owner).projections.isEmpty {
                return ["@_TLAReceiverVariantValue"]
            } else if !inherited.contains("Hashable") {
                return []
            }
            return ["@_TLAVariantValue"]
        }
        guard !outputs, let value = NestedValueMacro(enumeration) else { return [] }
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
        try expandMembers(of: node, declaration: original, in: host)
    }

    /// Initializers and the methods that read each `@In` domain belong to the author's struct so
    /// `Self` and the names of stored properties resolve as they do where the author wrote them.
    private static func authoringMembers(
        of declaration: some DeclGroupSyntax, syntax: StructModelSyntax, compiled: MacroCompilation, ownPart: Bool,
        system: WiredSystemSyntax.System?
    ) throws -> [DeclSyntax] {
        guard let model = declaration.as(StructDeclSyntax.self) else { return [] }
        let initializers = try modelInitializers(model, system: system, syntax: syntax, projectsState: !ownPart && compiled.projectsState,
            executable: !ownPart && compiled.hasMachine,
            positionType: !ownPart && compiled.carriesStorage ? syntax.refinementPositionType : nil,
            carriesStorage: compiled.carriesStorage)
        return initializers + operationInterface(syntax) + syntax.domainFunctions.map { DeclSyntax(stringLiteral: $0) }
    }

    package static func expandMembers(
        of node: AttributeSyntax, declaration original: some DeclGroupSyntax,
        prepared: Gate.DeclarationResult? = nil, links: LinkedDeclarations = ModelSourceCompiler.standardLinks,
        separateSurface: (([DeclSyntax]) -> Void)? = nil,
        in host: some MacroExpansionContext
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
                    return Gate.modelAttribute(in: outer) != nil
                }
                let result = prepared ?? Gate.check(declaration: model, nestedInModel: nested,
                    shared: links.target?.imports ?? ModelSourceCompiler.standardImports)
                result.diagnostics.forEach { context.diagnose($0) }
                guard result.diagnostics.isEmpty else { return [] }
                checked = result
                do {
                    system = try WiredSystemSyntax.read(model, checked: result)
                    if system?.needsEnabledReceipt == true,
                       !Gate.Record.namesMachine(model) || !host.lexicalContext.allSatisfy({ Gate.Record.namesMachine($0) }) {
                        throw SourceParseDiagnostic(message: "An inherited isEnabled query across files requires the SwiftTLAGate "
                            + "plugin to name this holder. Give the holder and enclosing types internal or wider access "
                            + "and only TLAKey type parameters, or declare the owned roles inside this model.", source: model.name)
                    }
                } catch let diagnostic as SourceParseDiagnostic {
                    context.diagnose(parserDiagnostic(diagnostic, in: declaration))
                    return []
                }
            }
        }
        // A holder's demand functions and checker binding use the same declaration identity.
        let receipt = declaration.as(StructDeclSyntax.self).flatMap { operationDemand(of: $0, in: context) }
        // The implementation must share private access with the authored method.
        // A separate target binding calls it through the model's typed accessors.
        var lexical: [DeclSyntax] = []
        if let model = declaration.as(StructDeclSyntax.self) {
            lexical = AttemptMethods.members(in: model, context: context)
            lexical += try MacroExpansionHost.OwnedMacro.childAccess(in: model)
            // Untranslated Swift may lean on a Set's order. `#check` runs it again on state rebuilt in new storage.
            if let checked = checked?.model, checked.actions.contains(where: { if case .untranslated? = $0.body.last { true } else { false } }) {
                let visibility = model.modifiers.contains { ["public", "open"].contains($0.name.text) } ? "public " : ""
                let stored = model.memberBlock.members.compactMap(Gate.StoredProperty.init).filter { !$0.setting && !$0.isMember }
                let rebuild = stored.map { "self.\($0.identifier.text) = SwiftTLA._rebuiltStorage(self.\($0.identifier.text), scale: scale)" }
                lexical.append("\(raw: visibility)mutating func _swiftTLARebuildStorage(scale: Int) { \(raw: rebuild.joined(separator: "\n")) }")
                // The check runs untranslated Swift with a 64-bit Int. Where Int is narrower the same code can compute
                // other values (`1 << 40`, an overflow), so the model does not build there.
                lexical.append("""
                    #if !_pointerBitWidth(_64)
                    #error("This model runs Swift the export cannot translate, and SwiftTLA checked it with a 64-bit Int. \
                    Int is narrower on this platform, so that Swift can compute other values here.")
                    #endif
                    """)
            }
            if checked != nil {
                // The turn order the model's last run left. Every run starts from it (`_TurnMemory`); it is not state.
                lexical.append("@_documentation(visibility: internal) public var _swiftTLATurns = SwiftTLA._TurnMemory()")
            }
            if system != nil {
                lexical.append("@_documentation(visibility: internal) public var _swiftTLARequests: SwiftTLA._MemberRequests?")
            }
        }
        // A template is a declaration, not a checked machine. Only a client
        // binding can contribute the plan for a concrete receiver.
        if let model = declaration.as(StructDeclSyntax.self), let header = checked?.header,
           header.parameters.isTemplate, checked?.model == nil {
            let storage = try modelInitializers(model, system: system)
            let accessors = try system.map { try SwiftBackend.ownedAccessors($0, sites: outputSites($0, in: context)) } ?? []
            var steps = try StructModelSyntax.templateSignatures(in: model, header: header) + bindingAccess(in: model, header: header)
            if header.output == nil {
                steps.append("public typealias Output = Swift.Never")
                steps.append("public typealias _Outputs = SwiftTLA._SilentOutputs")
            }
            steps += holderInputs(in: model, header: header)
            steps += try SwiftBackend.templateValueStep(in: model, header: header)
            return lexical + storage + accessors + steps + checkingMembers(of: model, header: header, checked: nil,
                target: links.target != nil, binding: receipt)
        }
        if system != nil {
            lexical.append("var _swiftTLATransport: SwiftTLA._InstalledTransport?")
        }
        if let model = declaration.as(StructDeclSyntax.self), let checked, checked.needsTargetNames,
           let header = checked.header, prepared == nil, Gate.Record.namesMachine(model),
           host.lexicalContext.allSatisfy({ Gate.Record.namesMachine($0) }) {
            // A model that refines another can itself be the target of a mapping.
            // Its sole process family accepts explicitly translated positions.
            let positions = Gate.NativeStorage(model, checked: checked).positions
            let positionType = StructModelSyntax.refinementPositionType(
                for: model, position: system == nil && positions.count == 1 ? positions.first : nil)
            let storage = try modelInitializers(model, system: system, projectsState: system == nil,
                executable: system == nil, positionType: positionType, carriesStorage: positionType != nil, targetBinding: true)
            var access = try storage + StructModelSyntax.templateSignatures(in: model, header: header)
                + bindingAccess(in: model, header: header, withinModule: true)
            // The turns between a process's awaits write the author's private state: this file declares them, and the
            // plugin's machine calls them.
            let continuations = StructModelSyntax.continuationMethods(in: model, checked: checked,
                memberSteps: system?.own?.memberSteps ?? [])
            for method in continuations ?? [] {
                var turn = AttemptMethods.implicit(method, in: declaration, context: context)
                turn.modifiers = turn.modifiers.filter { !["private", "fileprivate"].contains($0.name.text) }
                access.append(DeclSyntax(turn))
            }
            if var system {
                system.targetBinding = true
                access += services(of: model, system: system)
                access += serviceInterfaces(system, for: checked.witnessServices)
                access += linkedStorage(system, targetBinding: true)
                // Owned handlers run inside the lexical accessor. Only wire deliveries
                // call a handler from the generated extension in a different file.
                let linked = Set(system.members.filter(\.isLinked).map(\.handle))
                for handler in system.handlers where linked.contains(handler.memberHandle) {
                    access.append(bindingMethod(handler.declaration, visibility: ""))
                }
                for role in system.members + system.requirements {
                    let type = role.isLinked
                        ? "SwiftTLA.\(role.isCopies ? "LinkedCopies" : "LinkedDoor")<\(role.typeName)>"
                        : role.isCopies ? "[SwiftTLA.MemberID<\(role.typeName)>: \(role.typeName)]" : role.typeName
                    access.append("""
                        var \(raw: system.storage(role.handle)): \(raw: type) {
                            _read { yield _\(raw: role.handle) }
                            _modify { yield &_\(raw: role.handle) }
                        }
                        """)
                    if !role.isLinked {
                        access.append("""
                            mutating func _swiftTLAWith_\(raw: role.handle)<Result>(
                                choices _choices: SwiftTLA.ChoiceScript?, assertions _assertions: SwiftTLA._AuthoredAssertions?,
                                _ body: (inout \(raw: type)) throws -> Result
                            ) rethrows -> Result {
                                try body(&self[_swiftTLAChild_\(raw: role.handle): _choices, assertions: _assertions])
                            }
                            """)
                    }
                }
                access += try SwiftBackend.ownedAccessors(system, sites: outputSites(system, in: context))
                // A claim can be private to this file; the binding in the plugin's file reads it here.
                for (name, type) in SwiftBackend.forwardedReads(system) {
                    access.append("var \(raw: SwiftBackend.forwardedRead(name)): \(raw: type) { self.`\(raw: name)` }")
                }
                access.append("var _swiftTLAIsIdle = false")
                if system.members.contains(where: \.isLinked) {
                    access.append("var _swiftTLAPendingDeliveries: [Delivery] = []")
                    access.append("private var pendingDeliveries: [Delivery] { _swiftTLAPendingDeliveries }")
                }
            }
            if let output = header.output {
                let requests = output.name + "Requests"
                // It witnesses the public `_SaysOutputs`, so it has the model's access.
                let visibility = model.modifiers.contains { ["public", "open"].contains($0.name.text) } ? "public " : ""
                access.append("\(raw: visibility)var _swiftTLAOutputs = \(raw: requests)._ModelBinding()")
                access.append("var _swiftTLAArriving: [SwiftTLA.TransitionEffectObservation]?")
                access.append("""
                    private var outputs: \(raw: requests)._ModelBinding {
                        get { _swiftTLAOutputs }
                        _modify { yield &_swiftTLAOutputs }
                    }
                    """)
            }
            // The checked extension supplies the concrete types of suspended
            // values, including records belonging to another Swift module.
            if !header.processes.isEmpty {
                access.append("var _swiftTLALocals = _SwiftTLALocals()")
            }
            for position in positions {
                let initial = position.family == nil ? "Self._swiftTLAEntry" + position.suffix : "[:]"
                access.append("var \(raw: position.storage): \(raw: position.storedType) = \(raw: initial)")
            }
            // Only buffers owned by the action can be released. A dictionary
            // of linked copies is a projection of the link, even when empty.
            let fields = model.memberBlock.members.compactMap(Gate.StoredProperty.init).filter { !$0.setting && !$0.isMember }
            let buffers = InPlaceStepSyntax.emptyValues(of: fields.map(\.member))
            if !buffers.isEmpty {
                let clear = fields.compactMap { field in buffers[field.name].map { "self.\(field.identifier.text) = \($0)" } }
                access.append("mutating func _swiftTLAReleaseBuffers() { \(raw: clear.joined(separator: "\n")) }")
            }
            return lexical + access + checkingMembers(of: model, header: header, checked: nil,
                target: links.target != nil, binding: receipt)
        }
        // The generator expands the surface first. Keep that order when the compiler
        // requests all members together, including the authored attempt overloads.
        var surface: [DeclSyntax] = []
        let members = try emitMembers(of: node, declaration: declaration, checked: checked, system: system, links: links,
            separateSurface: { surface = $0 }, receipt: receipt, in: context)
        guard !members.isEmpty || !surface.isEmpty else { return [] }
        if let model = original.as(StructDeclSyntax.self),
           let token = InvariantQueryCollision.first(in: model, generated: surface + members) {
            let message = "Rename '\(token.sourceIdentifierName)'. SwiftTLA generates this name for invariant queries."
            host.diagnose(Diagnostic(node: Syntax(token), message: ModelDiagnostic("invariant-query-collision", message: message)))
            return []
        }
        separateSurface?(surface)
        var result = separateSurface == nil ? surface : []
        guard let model = declaration.as(StructDeclSyntax.self), let header = checked?.header else { return result + members }
        result += lexical
        result += members
        result += checkingMembers(of: model, header: header, checked: checked?.model,
                                  target: links.target != nil, binding: receipt)
        return result
    }

    /// A payload without a checking receipt still has a Swift input signature.
    /// Report which unmarked scalar arguments need a holder without inventing
    /// a root or a domain for them. Gate admits Bool, Int and String here; only
    /// Bool has a whole-type input domain.
    private static func holderInputs(in model: StructDeclSyntax, header: Gate.ModelHeader) -> [DeclSyntax] {
        guard !header.valueParameters.isEmpty, header.modelParameters.isEmpty else { return [] }
        var entries: [String] = [], reasons: [String] = []
        var inputs = 0
        for member in model.memberBlock.members {
            guard let method = member.decl.as(FunctionDeclSyntax.self),
                  let action = header.action(of: method, in: model) else { continue }
            inputs += 1
            let needed = action.parameters.compactMap { parameter -> String? in
                guard let type = header.payloadArgument(parameter) else { return nil }
                let message = "\(model.name.text) requires a value from its holder for '\(parameter.name)'. Supply an @In domain to check it alone."
                let required = "\(type).self != Swift.Bool.self"
                reasons.append("if \(required) { return \(String(reflecting: message)) }")
                return required
            }
            guard !needed.isEmpty else { continue }
            let name = method.name.trimmedDescription
            entries.append("case .\(name): return \(needed.joined(separator: " || "))")
        }
        guard !entries.isEmpty else { return [] }
        if entries.count != inputs { entries.append("default: return false") }
        return [
            """
            @_documentation(visibility: internal)
            public static var _swiftTLASentByHolder: Swift.String? {
                \(raw: reasons.joined(separator: "\n"))
                return nil
            }
            """,
            """
            @_documentation(visibility: internal)
            public static func _sentByHolder(_ input: StepInput) -> Swift.Bool {
                switch input {
                \(raw: entries.joined(separator: "\n"))
                }
            }
            """
        ]
    }

    private static func bindingMethod(_ method: FunctionDeclSyntax, visibility: String) -> DeclSyntax {
        var signature = method.signature.trimmed
        let original = signature.parameterClause.parameters
        let inputs: [(String, TypeSyntax)] = [
            ("_swiftTLAChoices", "SwiftTLA.ChoiceScript?"),
            ("_swiftTLAAssertions", "SwiftTLA._AuthoredAssertions?")
        ]
        let parameters = Array(original) + inputs.map { label, type in
            FunctionParameterSyntax(firstName: .identifier(label), colon: .colonToken(trailingTrivia: .space), type: type)
        }
        signature.parameterClause.parameters = FunctionParameterListSyntax(parameters.enumerated().map { index, parameter in
            parameter.with(\.trailingComma, index + 1 == parameters.count ? nil : .commaToken(trailingTrivia: .space))
        })
        let arguments = original.map { parameter in
            let label = parameter.firstName.text == "_" ? "" : parameter.firstName.text + ": "
            return label + (parameter.secondName ?? parameter.firstName).text
        } + inputs.map { "\($0.0): \($0.0)" }
        let attempt = method.signature.effectSpecifiers?.throwsClause == nil ? "" : "try "
        let name = Gate.Record.stepAccess(method.name.sourceIdentifierName)
        return """
            \(raw: visibility)mutating func \(raw: name)\(signature) {
                \(raw: attempt)self.\(method.name.trimmed)(\(raw: arguments.joined(separator: ", ")))
            }
            """
    }

    /// Keep the call in the private method's lexical scope. Only the client's
    /// generated binding imports this SPI and owns the process plan.
    private static func bindingAccess(
        in model: StructDeclSyntax, header: Gate.ModelHeader, withinModule: Bool = false
    ) -> [DeclSyntax] {
        guard withinModule || model.modifiers.contains(where: { $0.name.text == "public" }) else { return [] }
        let visibility = withinModule ? "" : "@_spi(SwiftTLABinding) public "
        var access = header.steps(in: model).map { bindingMethod($0, visibility: visibility) }
        if withinModule { return access }
        // A stored value can itself have a non-public type. Keep both the
        // typed read and its projection in scope, on the client's one visitor.
        if !header.modelParameters.isEmpty {
            let bounds = header.storedReceiverAssociatedTypes(in: model) + header.valueParameters
            let requirements = bounds.map { "\($0): Swift.Hashable & SwiftTLA.TLAValueType" }
            let clause = requirements.isEmpty ? "" : " where " + requirements.joined(separator: ", ")
            for field in model.memberBlock.members.compactMap(Gate.StoredProperty.init) {
                guard let visit = field.boundFieldVisit else { continue }
                access.append("""
                    @_spi(SwiftTLABinding) public static func \(raw: visit)<Visitor: SwiftTLA._HeldFieldVisitor<Self>>(
                        _ token: SwiftTLA.TLAStateProjection.Token, into visitor: inout Visitor
                    ) throws(Visitor.Failure)\(raw: clause) {
                        try visitor.field(token, { $0.\(field.identifier) }) { try $1.projected($0.tlaValue) }
                    }
                    """)
            }
        }
        // Selection and the role path belong to the checked client. The
        // declaring module only grants it access to the original getter.
        for (index, item) in model.memberBlock.members.enumerated() {
            if let type = header.suppliedType(at: index), type.genericArgumentClause == nil,
               let role = Gate.StoredProperty(item) {
                access.append("""
                    @_spi(SwiftTLABinding) public mutating func _swiftTLAWith_\(raw: role.name)<Result>(
                        choices _choices: SwiftTLA.ChoiceScript?, assertions _assertions: SwiftTLA._AuthoredAssertions?,
                        _ body: (inout \(type.trimmed)) throws -> Result
                    ) rethrows -> Result {
                        try body(&self[_swiftTLAChild_\(raw: role.name): _choices, assertions: _assertions])
                    }
                    """)
            }
            guard let claim = header.checks[index], claim.role == .invariant,
                  item.decl.is(VariableDeclSyntax.self) else { continue }
            let name = claim.name.unescapedSwift
            access.append("""
                @_spi(SwiftTLABinding) public var _swiftTLAInvariant_\(raw: name): Swift.Bool { self.\(raw: claim.name.swift) }
                """)
        }
        return access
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

    /// The very same declaration and lexical context as the whole-target compiler.
    private static func operationDemand(
        of model: StructDeclSyntax, in context: some MacroExpansionContext
    ) -> (module: String, record: Gate.Record)? {
        guard let file = context.location(of: model, at: .afterLeadingTrivia, filePathMode: .fileID)?
                .file.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              let slash = file.firstIndex(of: "/"), slash != file.startIndex, file.index(after: slash) < file.endIndex else {
            return nil
        }
        let module = String(file[..<slash])
        var enclosing = context.lexicalContext.reversed().compactMap {
            $0.as(StructDeclSyntax.self)?.name.text ?? $0.as(EnumDeclSyntax.self)?.name.text
        }
        if enclosing.last == model.name.text { enclosing.removeLast() }
        return (module, Gate.Record(model, file: file, enclosing: enclosing))
    }

    private static func checkingMembers(
        of model: StructDeclSyntax, header: Gate.ModelHeader, checked: Model?, target: Bool,
        binding: (module: String, record: Gate.Record)?
    ) -> [DeclSyntax] {
        let module = binding?.module ?? ""
        let identity = binding?.record ?? Gate.Record(model, file: "", enclosing: [])
        let witness: DeclSyntax = """
            @_documentation(visibility: internal)
            public static var _swiftTLADeclaration: (name: SwiftTLA.TLAValue.StringLiteralType, digest: SwiftTLA.TLAValue.StringLiteralType)? {
                (\(literal: identity.name), \(literal: identity.digest))
            }
            """
        // A generator round receives the complete target proof directly.
        if module == "SwiftTLA", target {
            guard let checked else { return [witness] }
            return [witness, """
                public static var _boundReduction: SwiftTLA._ModelReduction<Self>? {
                    .init(name: \(literal: identity.name), digest: \(literal: identity.digest),
                          symmetry: \(raw: Gate.symmetrySource(checked)))
                }
                """]
        }
        let judged = checked != nil
        // A template has neither a domain nor a reduction. Its concrete alias
        // supplies both, checking the source identity of the imported body.
        if header.parameters.isTemplate { return [witness] }
        let bindingCall = "SwiftTLA._ModelReduction<Self>.resolving(\(identity.signature(module: module)))"
        if !header.keyParameters.isEmpty {
            // Swift cannot infer the type of a stored static on a generic.
            // Resolve its operation here. Only the complete target can add
            // the concrete entry used by #check to the generic declaration.
            // Infer the call before the optional return context. Otherwise
            // Swift prefers the unbound overload for a fully checked key model.
            let type = judged ? "" : ": SwiftTLA._ModelReduction<Self>"
            return [witness, """
                public static var _boundReduction: SwiftTLA._ModelReduction<Self>? {
                    let plan\(raw: type) = \(raw: bindingCall)
                    return plan
                }
                """]
        }
        // Only a complete standalone declaration can execute without its target.
        // Leave the inferred result optional in that case. An unresolved
        // declaration requires the checked specialization even to compile.
        let annotation = judged ? "" : ": SwiftTLA._ModelReduction<Self>"
        let reduction: DeclSyntax = """
            @_documentation(visibility: internal)
            public static let _swiftTLAReduction\(raw: annotation) = \(raw: bindingCall)
            """
        let bound: DeclSyntax = """
            @_documentation(visibility: internal)
            public static var _boundReduction: SwiftTLA._ModelReduction<Self>? { Self._swiftTLAReduction }
            """
        return [reduction, bound, witness]
    }

    static func emitMembers(
        of node: AttributeSyntax, declaration: some DeclGroupSyntax, checked: Gate.DeclarationResult?,
        system: WiredSystemSyntax.System?, links: LinkedDeclarations, separateSurface: (([DeclSyntax]) -> Void)?,
        receipt: (module: String, record: Gate.Record)?, targetBinding: Bool = false, in context: some MacroExpansionContext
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
        // A holder keeps its checked operation facts when projecting its own fields.
        if let system, let host = declaration.as(StructDeclSyntax.self) {
            do {
                var invariantSites: [String: String] = [:]
                for claim in system.claims {
                    guard case .invariant = claim.kind else { continue }
                    invariantSites[claim.name] = location(from: claim.declaration, through: claim.declaration, in: context)
                }
                let sites = (handlers: outputSites(system, in: context), invariants: invariantSites)
                try refuseMemberOutputReads(host, system: system)
                guard system.own != nil else {
                    var members = targetBinding ? [] : linkedStorage(system)
                    members += holdsNoServiceCalls(system)
                    if !targetBinding { members += services(of: host, system: system) }
                    members += try SwiftBackend.systemMembers(system, host: host, model: checked?.model,
                        effects: checked?.effects, receipt: receipt, own: nil, sites: sites)
                    if !targetBinding { members += try modelInitializers(host, system: system) }
                    return identified(members, model: host, system: system, links: links,
                        effects: checked?.header?.output.map { $0.name + "Requests" }, dependencies: [:])
                }
                return try compiledMembers(declaration: declaration, links: links,
                    separateSurface: separateSurface, system: system, checked: checked,
                    targetBinding: targetBinding, in: context) { model in
                    try (targetBinding ? [] : linkedStorage(system) + services(of: host, system: system)) + holdsNoServiceCalls(system)
                        + SwiftBackend.systemMembers(system, host: host, model: checked?.model,
                            effects: checked?.effects, receipt: receipt, own: model, sites: sites)
                        // A process body names these in the author's file; the lexical expansion declares them.
                        + (targetBinding ? [] : serviceInterfaces(system, for: checked?.witnessServices ?? []))
                }
            } catch let diagnostic as SourceParseDiagnostic {
                context.diagnose(parserDiagnostic(diagnostic, in: declaration))
                return []
            }
        }
        return try leafMembers(of: declaration, checked: checked, links: links, separateSurface: separateSurface,
                               targetBinding: targetBinding, in: context)
    }

    private static func leafMembers(
        of declaration: some DeclGroupSyntax, checked: Gate.DeclarationResult?, links: LinkedDeclarations,
        separateSurface: (([DeclSyntax]) -> Void)? = nil,
        targetBinding: Bool, in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        try compiledMembers(declaration: declaration, links: links, separateSurface: separateSurface, checked: checked,
                            targetBinding: targetBinding, in: context) { compiled in
            let linked = try checked.flatMap {
                try singleLinkedMembers(of: declaration, checked: $0, compiled: compiled)
            }
            return try SwiftBackend.members(for: compiled) + (linked ?? []).map { DeclSyntax(stringLiteral: $0) }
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

    /// Bind only the actual owned values. Avoid their modifying accessors,
    /// which would deliver outputs during setup or publication.
    private static func serviceBinding(in host: StructDeclSyntax, owning roles: [WiredSystemSyntax.System.Member]) -> String {
        var body: [String] = []
        let properties = Gate.ServiceProperty.all(in: host)
        if !properties.isEmpty {
            body.append("""
                if let _calls {
                    guard let _gateway = _calls.gateway(as: (any Services).self) else {
                        throw _calls._gatewayMismatch(Self.self, expected: (any Services).self)
                    }
                    \(properties.map { "_model._swiftTLAConnected_\($0.name) = _gateway" }.joined(separator: "\n"))
                } else {
                    \(properties.map { "_model._swiftTLAConnected_\($0.name) = nil" }.joined(separator: "\n"))
                }
                """)
        }
        for role in roles where !role.isLinked {
            let value = "_model._" + role.handle
            if role.isCopies {
                body.append("""
                    if let _bind = \(role.typeName)._bindServices {
                        for _position in \(value).indices {
                            try _bind(&\(value).values[_position], _calls)
                        }
                    }
                    """)
            } else {
                body.append("try \(role.typeName)._bindServices?(&\(value), _calls)")
            }
        }
        let bind = body.isEmpty ? "nil" : "{ _model, _calls in\n\(body.joined(separator: "\n"))\n}"
        return """
            @_documentation(visibility: internal)
            public static var _bindServices: (@Sendable (inout Self, SwiftTLA.ServiceCalls?) throws -> Void)? {
                \(bind)
            }
            """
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
            """, DeclSyntax(stringLiteral: serviceBinding(in: host, owning: system.members))]
    }

    private static func outputSites(_ system: WiredSystemSyntax.System, in context: any MacroExpansionContext) -> [String: String] {
        Dictionary(uniqueKeysWithValues: system.handlers.compactMap { handler -> (String, String)? in
            let method = handler.declaration
            return location(from: method, through: method, in: context).map { (handler.memberHandle, $0) }
        })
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

    private static func compiledMembers(
        declaration: some DeclGroupSyntax, links: LinkedDeclarations, separateSurface: (([DeclSyntax]) -> Void)?,
        system: WiredSystemSyntax.System? = nil, checked: Gate.DeclarationResult? = nil,
        targetBinding: Bool = false, in context: any MacroExpansionContext,
        emit: (MacroCompilation) throws -> [DeclSyntax]
    ) throws -> [DeclSyntax] {
        do {
            let ownPart = system?.own != nil
            let (compiled, syntax, declarations) = try ModelSourceCompiler.parseForExpansion(declaration, linked: links,
                armLocation: { location(from: $0, through: $1, in: context) },
                invariantLocation: { location(from: $0, through: $0, in: context) }, own: system?.own, checked: checked, targetBinding: targetBinding)
            let surfaceOwner = system?.own?.checked ?? checked
            var surface = try structModelDeclarations(declarations, for: compiled, ownPart: ownPart,
                in: declaration, owner: surfaceOwner, context: context)
            if targetBinding {
                // The model's own file declares the continuation turns (`StructModelSyntax.continuationMethods`): the gate
                // plans a process read alone even when its types come from other files. This extension only calls them.
                surface.removeAll { item in
                    if let variable = item.as(VariableDeclSyntax.self) {
                        return variable.bindings.first?.accessorBlock == nil
                            || variable.bindings.first?.pattern.trimmedDescription == "outputs"
                    }
                    guard let function = item.as(FunctionDeclSyntax.self) else { return false }
                    return function.signature.effectSpecifiers?.asyncSpecifier != nil
                        || surfaceOwner?.implicitSteps[function.name.text] != nil
                }
                guard let checked, let model = declaration.as(StructDeclSyntax.self) else { throw ModelMacroError.invalidHost }
                let positions = Gate.NativeStorage(model, checked: checked).positions
                guard positions.count == checked.processes.count else { throw ModelMacroError.invalidHost }
                for (position, process) in zip(positions, checked.processes) where position.family == nil {
                    guard let plan = process.plan else { throw ModelMacroError.invalidHost }
                    let name = plan.entry.map { process.positions.cases[$0].name } ?? "finished"
                    surface.append("static var _swiftTLAEntry\(raw: position.suffix): \(raw: position.type) { .\(raw: name) }")
                }
            }
            let authoring = targetBinding
                ? operationInterface(syntax) + syntax.domainFunctions.map { DeclSyntax(stringLiteral: $0) }
                : try authoringMembers(of: declaration, syntax: syntax, compiled: compiled, ownPart: ownPart, system: system)
            let members = try emit(compiled) + authoring + (try SwiftBackend.answerMembers(for: compiled, holder: ownPart))
                + (sentByHolder(compiled).map { [$0] } ?? [])
            // A diagnosed emission failure must leave neither half of the expansion visible.
            if let separateSurface {
                separateSurface(surface)
                surface = []
            }
            guard let source = declaration.as(StructDeclSyntax.self), let dependencies = compiled.surface.implementationDependencies,
                  checked?.model != nil || system != nil || compiled.surface.effectsType != nil || !dependencies.isEmpty
            else { return surface + members }
            // The engine host emits the surface separately. Hash the same declaration
            // inputs in both hosts without invoking either generator a second time.
            return surface + identified(members, model: source, system: system, links: links, declarations: declarations,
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
    private static func structModelDeclarations(
        _ declarations: [DeclSyntax], for model: MacroCompilation, ownPart: Bool,
        in declaration: some DeclGroupSyntax, owner: Gate.DeclarationResult?, context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        declarations.compactMap { generated in
            // The system declares Configuration once. Its process consumes the same type.
            if ownPart, let record = generated.as(StructDeclSyntax.self),
               record.name.text == model.surface.authoredHeader?.configuration { return nil }
            if let method = generated.as(FunctionDeclSyntax.self) {
                if owner?.implicitSteps[method.name.text] != nil {
                    return DeclSyntax(AttemptMethods.implicit(method, in: declaration, context: context))
                }
                return GeneratedProcessWords(viewMode: .sourceAccurate).rewrite(generated).as(DeclSyntax.self) ?? generated
            }
            guard let attribute = generatedAttribute(for: generated, in: model) else { return generated }
            return DeclSyntax(stringLiteral: attribute.trimmedDescription + " " + generated.trimmedDescription)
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
                let owner = model.surface.typeName
                let fields = model.authoredConfigurationIdentityFields
                let names = fields.map { String(reflecting: $0) }.joined(separator: ", ")
                let identity = fields.isEmpty ? "" : ", formalIdentityFields: [\(names)]"
                return AttributeSyntax(stringLiteral: "@_TLAConfiguration(\(owner).self\(identity))")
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
        try expandExtensions(attachedTo: original, providingExtensionsOf: type, conformingTo: protocols, prepared: nil)
    }

    static func expandExtensions(
        attachedTo original: some DeclGroupSyntax, providingExtensionsOf type: some TypeSyntaxProtocol,
        conformingTo protocols: [TypeSyntax], prepared: Gate.DeclarationResult?
    ) throws -> [ExtensionDeclSyntax] {
        guard let declaration = try? AuthoredSwiftSource.complete(original),
              (try? ModelSourceCompiler.requireStructAuthoring(declaration)) != nil else { return [] }
        let systemMember = protocols.contains { $0.trimmedDescription.split(separator: ".").last == "SystemMemberModel" }
        let assumptionModel = protocols.contains { $0.trimmedDescription.split(separator: ".").last == "AssumptionModel" }
        let says = protocols.contains { $0.trimmedDescription.split(separator: ".").last == "_SaysOutputs" }
        let linked = protocols.contains { $0.trimmedDescription.split(separator: ".").last == "_LinkedModel" }
        let executable = protocols.contains { $0.trimmedDescription.split(separator: ".").last == "Model" }
        var extensions = try expandModelExtensions(attachedTo: declaration, providingExtensionsOf: type,
            conforming: !protocols.isEmpty, systemMember: systemMember, linkedModel: linked, executable: executable,
            assumptionModel: assumptionModel, prepared: prepared)
        // Swift asks the macro for each explicitly named conformance, including
        // this inherited one. Templates already supply it without a machine.
        let emitted = extensions.flatMap { item in
            item.inheritanceClause?.inheritedTypes.map { $0.type.trimmedDescription } ?? []
        }
        if emitted.contains("SwiftTLA.ModelDefinition") || emitted.contains("SwiftTLA.SystemMemberModel") {
            for role in ["CheckableModel", "_AuthoredStepAssertions"] where
                protocols.contains(where: { $0.trimmedDescription.split(separator: ".").last == role[...] }) {
                extensions.append(try ExtensionDeclSyntax("extension \(type): SwiftTLA.\(raw: role) {}"))
            }
        }
        // Swift checks Sendable where the type is defined. A generic
        // holder's machine conformance may be supplied by another module.
        if protocols.contains(where: { $0.trimmedDescription.split(separator: ".").last == "Sendable" }) {
            extensions.append(try ExtensionDeclSyntax("extension \(type): Swift.Sendable {}"))
        }
        // What a model with an `@Outputs` enum says is stored on it (`_swiftTLAOutputs`).
        guard says, declaresOutputs(declaration) || emitted.contains("SwiftTLA.Model") else { return extensions }
        return extensions + [try ExtensionDeclSyntax("extension \(type): SwiftTLA._SaysOutputs {}")]
    }

    /// Swift requests only the conformances the declaration still needs.
    /// A holdable model can supply `SystemMemberModel`, and an assumption-only model can supply `AssumptionModel`.
    package static func expandModelExtensions(
        attachedTo declaration: some DeclGroupSyntax, providingExtensionsOf type: some TypeSyntaxProtocol,
        conforming: Bool = true, systemMember: Bool = false, linkedModel: Bool = false,
        executable: Bool = false, assumptionModel: Bool = false, prepared: Gate.DeclarationResult? = nil,
        targetBinding: Bool = false
    ) throws -> [ExtensionDeclSyntax] {
        guard let model = declaration.as(StructDeclSyntax.self) else { return [] }
        // The member callback owns validation and generates the witnesses. Extending
        // a holder requires its header, never another operation or layout read.
        let checked: Gate.DeclarationResult?
        let header: Gate.ModelHeader?
        if let bound = prepared {
            checked = bound
            header = bound.header
        } else if Gate.hasMembers(model) {
            checked = nil
            header = try? Gate.modelHeader(model)
        } else {
            // A standalone leaf must resolve its storage and distinguish bodies
            // that require the target's imported declarations.
            checked = Gate.check(declaration: model, shared: ModelSourceCompiler.standardImports)
            header = checked?.header
        }
        guard let header else { return [] }
        if header.parameters.isTemplate {
            var extensions = [try ExtensionDeclSyntax("extension \(type): SwiftTLA._AuthoredStepAssertions {}")]
            extensions.append(try ExtensionDeclSyntax("extension \(type): SwiftTLA.Model {}"))
            // A payload model can participate in the owner's field walk as soon
            // as its stored elements have value witnesses. Its methods still
            // accept every Sendable element when run directly.
            if !header.valueParameters.isEmpty, header.modelParameters.isEmpty, !header.isSystem,
               header.processes.isEmpty, header.output == nil {
                let fields = model.memberBlock.members.compactMap(Gate.StoredProperty.init)
                let names = fields.filter { !$0.setting }.map(\.name)
                    .sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
                let visits = names.map { name in
                    let token = "SwiftTLA._nativeFormalProjectionToken(validating: \(String(reflecting: name)))!"
                    return "try visitor.field(\(token), { $0.`\(name)` }) { try $1.projected($0.tlaValue) }"
                }
                let settings = fields.filter(\.setting).map(\.name)
                let members = SwiftBackend.holderFields("Self", read: visits, settings: settings, members: [])
                let constraints = header.valueParameters.map { "\($0): Swift.Hashable & SwiftTLA.TLAValueType" }.joined(separator: ", ")
                extensions.append(try ExtensionDeclSyntax("""
                    extension \(type): SwiftTLA._HeldFields where \(raw: constraints) {
                        \(raw: members)
                    }
                    """))
            }
            return extensions
        }
        if header.isSystem {
            var extensions = systemMember ? [try ExtensionDeclSyntax("extension \(type): SwiftTLA.SystemMemberModel {}")] : []
            if linkedModel {
                extensions.append(try ExtensionDeclSyntax(
                    "extension \(type): SwiftTLA._LinkedModel, SwiftTLA._LinkedComposable {}"))
            }
            if executable {
                extensions.append(try ExtensionDeclSyntax("extension \(type): SwiftTLA.Model, SwiftTLA._HeldFields {}"))
            }
            return extensions
        }
        guard let checked, checked.diagnostics.isEmpty else { return [] }
        // Keep the Hashable conformance with its checked witnesses. If the
        // attached macro claims it first, Swift may also try to synthesize ==.
        if checked.needsTargetNames, !targetBinding, Gate.Record.namesMachine(model) { return [] }
        let storage = Gate.NativeStorage(model, checked: checked)
        guard storage.hasMachine else { return try assumptionExtensions(of: model, type: type, conforming: assumptionModel) }
        var extensions: [ExtensionDeclSyntax] = []
        // The member macro writes the protocol's members for the same answer (`singleLinkedMembers`).
        if linkedModel || executable, ModelSourceCompiler.supportsValueStep(model, checked: checked) {
            if linkedModel {
                extensions.append(try ExtensionDeclSyntax(
                    "extension \(type): SwiftTLA._LinkedModel, SwiftTLA._LinkedComposable {}"))
            }
            if executable {
                extensions.append(try ExtensionDeclSyntax("extension \(type): SwiftTLA.Model {}"))
            }
        }
        guard conforming else { return extensions }
        let refinement = ModelSourceCompiler.isParameterlessRefinementTarget(model)
        let configured = !storage.settings.isEmpty
        let hasActions = storage.hasActions
        // Make the inherited witnesses explicit. In an attached extension Swift
        // otherwise tries to infer _SwiftTLACheckerSubject through the conformance being formed.
        var roles = ["SwiftTLA.StateMachine", "SwiftTLA.GeneratedModelMachine", "SwiftTLA.ModelDefinition",
                     "SwiftTLA.GeneratedModelFields", "Swift.Hashable", "Swift.Equatable"]
        if configured || refinement { roles.append("SwiftTLA.ConfiguredGeneratedModel") }
        if refinement { roles.append("SwiftTLA.ParameterlessGeneratedModel") }
        if hasActions {
            roles += ["SwiftTLA.LiveMachine", "SwiftTLA.ActorMachine", "SwiftTLA.PublicDispatchMachine"]
            roles.append(configured ? "SwiftTLA.ConfiguredActorMachine" : "SwiftTLA.UnconfiguredActorMachine")
            roles.append("SwiftTLA._PublicActionChecking")
            if !Gate.ServiceProperty.all(in: model).isEmpty { roles.append("SwiftTLA.ServiceMachine") }
        }
        if systemMember {
            roles.append("SwiftTLA.SystemMemberMachine")
            if !configured { roles.append("SwiftTLA.UnconfiguredSystemMemberMachine") }
            roles.append("SwiftTLA.SystemMemberModel")
            roles.append("SwiftTLA._HeldFields")
        }
        return [try ExtensionDeclSyntax("extension \(type): \(raw: roles.joined(separator: ", ")) {}")] + extensions
    }

    /// The one model protocol (`_LinkedModel`) on a model without members: its inputs are its machine's actions, its
    /// turns its process turns, numbered as the machine numbers them (`_heldTurns`), and what it says is its own
    /// `@Outputs` enum, all on its one link, to its holder. Each step is the author's method on the struct, as the one
    /// runtime takes it (`_heldTake`, `_apply`). The most each step says is the gate's count of its sends
    /// (`Stmt.mostMessages`). An awaiting caller receives an action's result through `_answer`.
    static func singleLinkedMembers(of model: some DeclGroupSyntax, checked: Gate.DeclarationResult, compiled: MacroCompilation) throws -> [String]? {
        // Assumption-only declarations have settings to check, but no stored member to project.
        guard compiled.hasMachine, let formal = checked.model else { return nil }
        let says = declaresOutputs(model)
        let capacity = SwiftBackend.Capacity(effects: checked.effects, receipt: nil, links: [], outputs: says, source: model)
        // The machine keeps its process's position as `pc`; the export names it as the gate does.
        let positionName = formal.processes.first.map { process in
            let field = formal.fields[process.position.index].name
            return ", position: " + String(reflecting: field.tla ?? field.unescapedSwift)
        } ?? ""
        let kept = formal.processes.first?.plan?.locals.isEmpty == false ? ", locals: Self._embeddedLocals" : ""
        // A stored member always supplies its fields and completion condition,
        // even when a procedure prevents direct turn dispatch.
        let storage = model.as(StructDeclSyntax.self).map { Gate.NativeStorage($0, checked: checked) }
        let projection = """
            public var _linkedFormal: SwiftTLA.TLAValue {
                SwiftTLA._LinkedFormal.record(try? SwiftTLA._heldFormal(Self.self, self)\(positionName)\(kept))
            }
            """
        let completion = SwiftBackend.finishedProcesses(positions: storage?.positions.map { ($0.storage, $0.family != nil) } ?? [])
        guard compiled.surface.emitsValueStep else { return [projection, completion] }
        let turns = checked.processes.flatMap(\.steps).map { formal.actions[$0] }
        let families = checked.processes.contains { $0.family != nil }
        let site = families ? "_turn.site" : "_turn"
        let stepNames = Set(turns.map(\.name.unescapedSwift))
        let inputs = formal.actions.filter { !stepNames.contains($0.name.unescapedSwift) }
        let hasActions = !formal.actions.isEmpty || !compiled.surface.actionCases.isEmpty
        let inputSends = says && !inputs.isEmpty ? """
            if let _request = Self._stepInput(_input) {
                return SwiftTLA.LinkSlots([Self.plan(of: _request).toHolder])
            }
            """ : ""
        // A procedure's machine case carries its scope, even when its exported label is just the step name.
        let turnActions = compiled.insideTurnActions.enumerated().map { turn in
            "case \(turn.offset + 1): .\(turn.element.swiftIdentifier)"
        }
        let turnNames = turns.enumerated().map { turn in
            "case \(turn.offset + 1): \(String(reflecting: turn.element.name.tla ?? turn.element.name.unescapedSwift))"
        }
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
        let flag = nativeBoolTypeTokens.joined()
        var members: [String] = []
        if says, !model.memberBlock.members.contains(where: { $0.decl.as(EnumDeclSyntax.self)?.name.text == "Output" }) {
            members.append("public typealias Output = _Said")
        }
        if let host = model.as(StructDeclSyntax.self) { members.append(serviceBinding(in: host, owning: [])) }
        if says { members.append(try capacity.plan(inputs.map { $0.name.unescapedSwift })) }
        members += [
            "public typealias _Input = Action",
            families ? "public typealias _Turn = SwiftTLA._BoundTurn<Action>"
                : "public typealias _Turn = SwiftTLA.TLAValue.IntegerLiteralType",
            "public typealias _Said = \(says ? "_Outputs.Output" : "SwiftTLA._NoOutput")",
            said,
            "public static var _fixedTurns: [_Turn]? { \(families ? "nil" : "Self._heldTurns") }",
            """
            public func _turns<_E: Error>(_ _visit: (_Turn) throws(_E) -> Void) throws(_E) {
                for _turn in \(families ? "Self._boundTurns(on: self)" : "Self._heldTurns") { try _visit(_turn) }
            }
            """,
            """
            public static func _sends(_ _turn: _Turn) -> SwiftTLA.LinkSlots {
                \(try capacity.turn(site, owned: false))
            }
            """,
            """
            public static func _sends(_ _input: _Input) -> SwiftTLA.LinkSlots {
                \(inputSends)
                \(hasActions ? "return SwiftTLA.LinkSlots([0])" : "")
            }
            """,
            """
            public mutating func _take(_ _turn: _Turn, includeStutters _includeStutters: \(flag),
                                       services _services: SwiftTLA.ServiceCalls?, choices _choices: SwiftTLA.ChoiceScript?,
                                       assertions _assertions: SwiftTLA._AuthoredAssertions?) throws -> \(flag) {
                try Self._heldTake(_turn, on: &self, includeStutters: _includeStutters,
                                   services: _services, choices: _choices, assertions: _assertions)
            }
            """,
            projection,
            families ? "public static func _ownedAction(_ _turn: _Turn) -> Action? { _turn.action }" : """
            public static func _ownedAction(_ _turn: _Turn) -> Action? {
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
            """
        ]
        members.append(completion)
        return members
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
