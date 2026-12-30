import SwiftBasicFormat
import SwiftDiagnostics
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import enum SwiftTLAGateCore.Gate
import SwiftTLADeclarationExpansion
import SwiftTLACompiler
import SwiftTLACompilerSupport
import SwiftTLA

/// The macros a host outside the compiler expands: swifttla-generate, and tests that compare its output with the
/// macro plugin's and `CompiledModel`'s. Each host gives every macro the declarations that enclose it
/// (`allMacroLexicalContexts()`), as the compiler does.
///
/// The table repeats the names, roles and conformances declared by `SwiftTLADeclarations` and `SwiftTLAMacros`.
/// (`MacroTableAgreementTests` checks that they agree).
///
/// SwiftSyntax's `expand(macroSpecs:)` reparses generated members at its default nesting limit. The bounded
/// engine generator delegates the other roles to SwiftSyntax and writes the model's formatted members directly.
package enum MacroExpansionHost {
    fileprivate static let modelConformances: [TypeSyntax] = [
        "CheckableModel", "ModelDefinition", "StateMachine", "ConfiguredGeneratedModel", "SystemMemberModel", "AssumptionModel", "_SaysOutputs",
        "Hashable", "Equatable", "GeneratedModelFields", "GeneratedModelMachine", "PublicDispatchMachine",
        "ParameterlessGeneratedModel", "LiveMachine", "ActorMachine", "UnconfiguredActorMachine", "ConfiguredActorMachine", "_PublicActionChecking",
        "ServiceMachine", "UnconfiguredSystemMemberMachine", "SystemMemberMachine",
        "_LinkedModel", "_LinkedComposable", "SwiftTLA.Model", "_HeldFields", "_AuthoredStepAssertions",
        "Swift.Sendable"
    ]

    // The same one-line macro types the compiler plugin declares, except the model macro, which checks the nesting.
    package struct ModelMacro: MemberMacro, MemberAttributeMacro, ExtensionMacro {
        fileprivate struct Expansion: ModelExpansion {}

        package static func expansion(
            of node: AttributeSyntax,
            providingMembersOf declaration: some DeclGroupSyntax,
            conformingTo protocols: [TypeSyntax],
            in context: some MacroExpansionContext
        ) throws -> [DeclSyntax] {
            try withinNestingLimit(Expansion.expansion(
                of: node, providingMembersOf: declaration, conformingTo: protocols, in: context))
        }

        package static func expansion(
            of node: AttributeSyntax,
            attachedTo declaration: some DeclGroupSyntax,
            providingAttributesFor member: some DeclSyntaxProtocol,
            in context: some MacroExpansionContext
        ) throws -> [AttributeSyntax] {
            try Expansion.expansion(of: node, attachedTo: declaration, providingAttributesFor: member, in: context)
        }

        package static func expansion(
            of node: AttributeSyntax,
            attachedTo declaration: some DeclGroupSyntax,
            providingExtensionsOf type: some TypeSyntaxProtocol,
            conformingTo protocols: [TypeSyntax],
            in context: some MacroExpansionContext
        ) throws -> [ExtensionDeclSyntax] {
            try withinNestingLimit(Expansion.expansion(
                of: node, attachedTo: declaration, providingExtensionsOf: type, conformingTo: protocols, in: context))
        }
    }
    package struct AuthoredConfigurationMacro: AuthoredConfigurationExpansion {}
    package struct ConfigurationDomainMacro: ConfigurationDomainExpansion {}
    package struct FormalNameMacro: FormalNameExpansion {}
    package struct ProcessMacro: ProcessExpansion {}
    package struct ProcessWitnessMacro: ProcessWitnessExpansion {}
    package struct LinkedMacro: LinkedExpansion {}
    package struct OwnedMacro: OwnedExpansion {}
    package struct StateFieldMacro: StateFieldExpansion {}
    package struct StartMembersMacro: StartMembersExpansion {}
    package struct AttemptMacro: AttemptExpansion {}
    package struct ServiceMacro: ServiceExpansion {}
    package struct FiniteEnumMacro: FiniteEnumExpansion {}
    package struct ValueEnumMacro: ValueEnumExpansion {}
    package struct RecordValueMacro: RecordValueExpansion {}
    package struct VariantValueMacro: VariantValueExpansion {}
    package struct SharedTypeMacro: SharedTypeExpansion {}
    package struct LibraryMacro: LibraryExpansion {}
    package struct WhenMacro: WhenExpansion {}
    package struct OneOfMacro: OneOfExpansion {}
    package struct AnyOfMacro: AnyOfExpansion {}
    package struct ChooseMacro: ChooseExpansion {}

    package static let macros: [String: MacroSpec] = [
        "TLAModel": MacroSpec(type: ModelMacro.self, conformances: modelConformances),
        "_TLAActionPayloads": MacroSpec(type: ModelMacro.self),
        "_TLAFiniteEnum": MacroSpec(type: FiniteEnumMacro.self, conformances: [
            "CaseIterable", "FiniteTLAValueDomain", "FormalCollectionElement", "_ModelValueEnum"
        ]),
        "_TLAValueEnum": MacroSpec(type: ValueEnumMacro.self),
        "_TLARecordValue": MacroSpec(type: RecordValueMacro.self, conformances: ["_GeneratedRecordValue"]),
        "_TLAVariantValue": MacroSpec(type: VariantValueMacro.self, conformances: ["TLAValueType"]),
        "_TLAReceiverRecordValue": MacroSpec(type: RecordValueMacro.self, conformances: [
            "_GeneratedRecordValue", "FormalRecordValue", "TLAValueType", "TLAValueConvertible",
            "TypedExpression", "StateExprConvertible", "Swift.Hashable", "Swift.Equatable"
        ]),
        "_TLAReceiverVariantValue": MacroSpec(type: VariantValueMacro.self, conformances: [
            "TLAValueType", "TLAValueConvertible", "TypedExpression", "StateExprConvertible", "Swift.Hashable", "Swift.Equatable"
        ]),
        "_TLAConfiguration": MacroSpec(type: AuthoredConfigurationMacro.self, conformances: ["GeneratedModelConfiguration"]),
        "TLAName": MacroSpec(type: FormalNameMacro.self),
        "TLATag": MacroSpec(type: FormalNameMacro.self),
        "Process": MacroSpec(type: ProcessMacro.self),
        "_TLAProcessWitness": MacroSpec(type: ProcessWitnessMacro.self),
        "StateView": MacroSpec(type: FormalNameMacro.self),
        "Action": MacroSpec(type: FormalNameMacro.self),
        "Step": MacroSpec(type: FormalNameMacro.self),
        "Invariant": MacroSpec(type: FormalNameMacro.self),
        "Refinement": MacroSpec(type: FormalNameMacro.self),
        "Assumption": MacroSpec(type: FormalNameMacro.self),
        "Symmetry": MacroSpec(type: FormalNameMacro.self),
        "Reachable": MacroSpec(type: FormalNameMacro.self),
        "Constraint": MacroSpec(type: FormalNameMacro.self),
        "ActionConstraint": MacroSpec(type: FormalNameMacro.self),
        "Eventually": MacroSpec(type: FormalNameMacro.self),
        "AlwaysEventually": MacroSpec(type: FormalNameMacro.self),
        "EventuallyAlways": MacroSpec(type: FormalNameMacro.self),
        "LeadsTo": MacroSpec(type: FormalNameMacro.self),
        "Temporal": MacroSpec(type: FormalNameMacro.self),
        "Owned": MacroSpec(type: OwnedMacro.self),
        "_TLAStateField": MacroSpec(type: StateFieldMacro.self),
        "_TLAStartMembers": MacroSpec(type: StartMembersMacro.self),
        "_TLAAttempt": MacroSpec(type: AttemptMacro.self),
        "Linked": MacroSpec(type: LinkedMacro.self),
        "Service": MacroSpec(type: ServiceMacro.self),
        "Outputs": MacroSpec(type: FormalNameMacro.self),
        "Fairness": MacroSpec(type: FormalNameMacro.self),
        "Fair": MacroSpec(type: FormalNameMacro.self),
        "Unfair": MacroSpec(type: FormalNameMacro.self),
        "In": MacroSpec(type: ConfigurationDomainMacro.self),
        "when": MacroSpec(type: WhenMacro.self),
        "oneOf": MacroSpec(type: OneOfMacro.self),
        "anyOf": MacroSpec(type: AnyOfMacro.self),
        "choose": MacroSpec(type: ChooseMacro.self),
        "TLAShared": MacroSpec(type: SharedTypeMacro.self, conformances: [
            "CaseIterable", "FiniteTLAValueDomain", "FormalCollectionElement", "_ModelValueEnum", "_GeneratedRecordValue",
            "TLAValueType"
        ]),
        "TLALibrary": MacroSpec(type: LibraryMacro.self, conformances: ["TLALinked"])
    ]
}

extension MacroExpansionHost {
    package static func parseEngineSource(_ source: String) throws -> SourceFileSyntax {
        try AuthoredSwiftSource.parse(source)
    }

    /// Generates one engine source file: a model, or the shared types and libraries the models link. `target` is every
    /// source file of the engine models' target: a model may name a `@TLAShared` type of any of them, also one the
    /// runtime this tool was built with does not have yet.
    package static func expandEngineSource(
        _ file: SourceFileSyntax, target: [SourceFileSyntax] = [], in context: BasicMacroExpansionContext
    ) throws -> String {
        let current = try target.isEmpty ? nil : sourceDeclarations(in: target)
        if isLinkedDeclarations(file) { return try expandDeclarations(file, in: context).description }
        return try expandEngineModel(file, in: context, links: LinkedDeclarations(TLAStandardLibrary.linked, target: current))
    }

    /// Swift checks these witnesses in the original module. Only the lexical
    /// macro declares storage and initializers, which need private field access.
    package static func importedMembers(
        _ models: [Gate.Result.ImportedModel], module: String,
        libraries: [String: [SourceFileSyntax]], siblings: [SourceFileSyntax]
    ) throws -> String {
        guard !models.isEmpty else { return "" }
        var output = ["import SwiftTLAMacros"] + Set(models.flatMap(\.modules)).sorted().map { "import " + $0 }
        var declarations: [[String]: LinkedDeclarations] = [:]
        for binding in models {
            let model = binding.declaration
            guard binding.record.canExtend, let file = model.root.as(SourceFileSyntax.self) else {
                throw SourceParseDiagnostic(message: "A model using imported declarations must have internal or wider access.",
                                            source: model.name)
            }
            let links: LinkedDeclarations
            if let shared = declarations[binding.modules] {
                links = shared
            } else {
                let files = siblings + binding.modules.flatMap { libraries[$0] ?? [] }
                links = try LinkedDeclarations(TLAStandardLibrary.linked, target: sourceDeclarations(in: files))
                declarations[binding.modules] = links
            }
            let context = BasicMacroExpansionContext(sourceFiles: [file: .init(moduleName: module, fullFilePath: binding.file)])
            guard let attribute = Gate.modelAttribute(in: model) else { throw EngineExpansionError.unsupportedLayout }
            var system = try WiredSystemSyntax.read(model, checked: binding.owner)
            system?.targetBinding = true
            // The attached role already owns the authored overloads and lending
            // accessors. Only implicit process turns need bodies in this extension.
            let members = try ModelMacro.Expansion.emitMembers(of: attribute, declaration: model, checked: binding.owner,
                system: system, links: links, separateSurface: nil, receipt: (module, binding.record),
                targetBinding: true, in: context)
            if let error = context.diagnostics.first {
                throw SourceParseDiagnostic(message: error.message, source: error.node)
            }
            let emitsStep = ModelSourceCompiler.supportsValueStep(model, checked: binding.owner)
            if !Gate.hasMembers(model) {
                let extensions = try ModelMacro.Expansion.expandModelExtensions(attachedTo: model,
                    providingExtensionsOf: IdentifierTypeSyntax(name: model.name), systemMember: true,
                    linkedModel: true, executable: true, prepared: binding.owner, targetBinding: true)
                output += extensions.map(\.trimmedDescription)
                output.append("extension \(binding.record.name): SwiftTLA.CheckableModel, SwiftTLA._AuthoredStepAssertions {}")
            }
            if emitsStep, binding.owner.header?.output == nil {
                output.append("extension \(binding.record.name): SwiftTLA._SaysOutputs { public typealias _Outputs = SwiftTLA._SilentOutputs }")
            }
            output.append("extension \(binding.record.name) {\n"
                + members.map(\.trimmedDescription).joined(separator: "\n") + "\n}")
        }
        return output.joined(separator: "\n")
    }

    /// The driver reads each source once. Both the registry and the expansions consume that same census.
    package struct EngineTarget {
        private let files: [(name: String, file: SourceFileSyntax)]
        private let links: LinkedDeclarations
        private let owners: [String: Gate.DeclarationResult]

        package init(names: [String], clients selfChecks: [String] = [], parse: (String) throws -> SourceFileSyntax) throws {
            var inputs: [(name: String, file: SourceFileSyntax)] = []
            for name in names.sorted() {
                guard inputs.last?.name != name else { throw EngineExpansionError.duplicateDeclaration(name) }
                inputs.append((name, try parse(name)))
            }
            let index = try sourceDeclarations(in: inputs.map(\.file))
            var linked: [(name: String, file: SourceFileSyntax)] = []
            var clients: [(name: String, file: SourceFileSyntax)] = []
            for input in inputs {
                if isLinkedDeclarations(input.file) { linked.append(input) } else { clients.append(input) }
            }
            let order = try Self.modelOrder(clients.map(\.file), declarations: index)
            files = linked + order.map { clients[$0] }
            links = LinkedDeclarations(TLAStandardLibrary.linked, target: index)
            let checks = try selfChecks.sorted().map { ($0, try parse($0)) }
            let target = Gate.engineDeclarations(in: inputs + checks)
            guard target.diagnostics.isEmpty else {
                throw EngineExpansionError.expansion(target.diagnostics.map(\.description).joined(separator: "\n"))
            }
            owners = target.declarations
            for (file, _) in clients {
                guard let owner = owners[file] else {
                    throw EngineExpansionError.expansion("Missing checked engine declaration in \(file).")
                }
                guard owner.header?.parameters.isTemplate == true || owner.model != nil else {
                    throw EngineExpansionError.expansion("Missing checked engine body in \(file).")
                }
            }
        }

        /// Keep commit eligibility with the operation it was proved for.
        private func commitments(_ owner: Gate.DeclarationResult) -> String {
            guard owner.header?.parameters.isTemplate != true, let model = owner.model,
                  !owner.inputCommitments.isEmpty else { return "" }
            let cases = owner.inputCommitments.map { "case .`\($0.name)`: return \($0.inPlace)" }
            return """

            extension \(model.name.swift) {
                static func _inputCommitsInPlace(_ input: StepInput) -> Bool {
                    switch input {
                    \(cases.joined(separator: "\n        "))
                    }
                }
            }

            """
        }

        /// All declaration files precede their clients. Keep the existing compiler as the
        /// resolver of reached operations, including cycle and missing-helper diagnostics.
        package func expand(
            only requested: String? = nil
        ) throws -> [(name: String, source: String)] {
            let selected = files.filter { requested == nil || $0.name == requested }
            guard !selected.isEmpty else { throw EngineExpansionError.expansion(requested ?? "empty engine target") }
            var outputs: [(name: String, source: String)] = []
            for (name, file) in selected {
                let context = BasicMacroExpansionContext(
                    sourceFiles: [file: .init(moduleName: "SwiftTLA", fullFilePath: name)])
                let result = Result {
                    if let owner = owners[name] {
                        return try MacroExpansionHost.expandEngineModel(file, in: context, prepared: owner, links: links) + commitments(owner)
                    }
                    return try MacroExpansionHost.expandDeclarations(file, in: context).description
                }
                let errors = context.diagnostics.filter { $0.diagMessage.severity == .error }
                guard errors.isEmpty else {
                    throw EngineExpansionError.expansion(errors.map { "\(name): \($0.message)" }.joined(separator: "\n"))
                }
                let source: String
                do {
                    source = try result.get()
                } catch { throw EngineExpansionError.expansion("\(name): \(error)") }
                outputs.append((name, source))
            }
            return outputs
        }

        /// Each model file has a single top-level owner. Reuse the gate's role
        /// references and the compiler's one-based dependency order.
        private static func modelOrder(_ files: [SourceFileSyntax], declarations: LinkedDeclarations.Target) throws -> [Int] {
            var numbers: [String: Int] = [:]
            var requirements: [Set<String>] = []
            for (index, file) in files.enumerated() {
                guard let owner = file.statements.lazy.compactMap({ $0.item.asProtocol(DeclGroupSyntax.self) })
                    .first(where: { modelAttribute(of: $0) != nil }),
                    let name = owner.asProtocol(NamedDeclSyntax.self)?.name.sourceIdentifierName
                else { throw EngineExpansionError.unsupportedLayout }
                guard declarations.byName[name] == nil, numbers.updateValue(index + 1, forKey: name) == nil else {
                    throw EngineExpansionError.duplicateDeclaration(name)
                }
                requirements.append(owner.as(StructDeclSyntax.self).map(Gate.heldTypes) ?? [])
            }
            let dependencies = try requirements.map { held in
                try held.sorted().map { name in
                    guard let number = numbers[name] else {
                        throw EngineExpansionError.expansion("Missing held engine model: \(name).")
                    }
                    return number
                }.sorted()
            }
            guard dependencies.contains(where: { !$0.isEmpty }) else { return Array(files.indices) }
            let result = try DependencyOrder.run(.init(dependencies: dependencies))
            guard result.cycle.isEmpty else {
                let names = numbers.sorted { $0.value < $1.value }.map(\.key)
                let path = result.cycle.map { names[$0 - 1] }.joined(separator: " → ")
                throw EngineExpansionError.expansion("Cyclic engine composition: " + path)
            }
            return result.order.map { $0 - 1 }
        }
    }

    package static func sourceDeclarations(in files: [SourceFileSyntax]) throws -> LinkedDeclarations.Target {
        var index = LinkedDeclarations.Target()
        for case let declaration? in files.flatMap(\.statements).map({ $0.item.asProtocol(DeclGroupSyntax.self) }) {
            guard let kind = linkedAttribute(of: declaration),
                  let identifier = declaration.asProtocol(NamedDeclSyntax.self)?.name else { continue }
            let name = identifier.sourceIdentifierName
            guard index.byName[name] == nil else { throw EngineExpansionError.duplicateDeclaration(name) }
            if kind == "TLALibrary" {
                guard let library = declaration.as(EnumDeclSyntax.self) else { throw EngineExpansionError.unsupportedLayout }
                let helpers = librarySyntax(of: library)
                index.byName[name] = .library(helpers)
                index.imports.append(Gate.foldedLink(DeclSyntax(helpers.with(\.attributes, library.attributes))))
            } else {
                let type = sharedSyntax(of: declaration)
                index.byName[name] = .value(type)
                index.imports.append(Gate.foldedLink(type))
            }
        }
        return index
    }

    /// `TLAShared` or `TLALibrary` when that is the declaration's attribute.
    private static func linkedAttribute(of declaration: some DeclGroupSyntax) -> String? {
        declaration.attributes.lazy.compactMap { $0.as(AttributeSyntax.self)?.attributeName.as(IdentifierTypeSyntax.self)?.name.text }
            .first { ["TLAShared", "TLALibrary"].contains($0) }
    }

    /// Whether the file holds imports, then only `@TLAShared` types and `@TLALibrary` enums.
    private static func isLinkedDeclarations(_ file: SourceFileSyntax) -> Bool {
        let declarations = file.statements.filter { !$0.item.is(ImportDeclSyntax.self) }
        return !declarations.isEmpty && declarations.allSatisfy { statement in
            guard let group = statement.item.asProtocol(DeclGroupSyntax.self), group.attributes.count == 1,
                  case .attribute(let attribute)? = group.attributes.first, attribute.arguments == nil,
                  let name = attribute.attributeName.as(IdentifierTypeSyntax.self)?.name.text else { return false }
            return ["TLAShared", "TLALibrary"].contains(name)
        }
    }

    private static func expandDeclarations(
        _ file: SourceFileSyntax, in context: BasicMacroExpansionContext
    ) throws -> SourceFileSyntax {
        try AuthoredSwiftSource.requireComplete(file)
        // A complete target has already bound each helper by declaration.
        // Its runtime needs the Swift body only. Keep the original access and
        // stored properties, including those omitted from the formal input.
        var runtime = file
        for index in file.statements.indices {
            let item = file.statements[index]
            guard let declaration = item.item.asProtocol(DeclGroupSyntax.self),
                  linkedAttribute(of: declaration) == "TLALibrary" else { continue }
            var library = try libraryDeclaration(declaration)
            library.attributes = []
            library.leadingTrivia = item.leadingTrivia
            runtime.statements[index].item = .decl(DeclSyntax(library))
        }
        let expanded = runtime.expand(macroSpecs: macros, contextGenerator: { node in
            BasicMacroExpansionContext(sharingWith: context, lexicalContext: node.allMacroLexicalContexts())
        }, indentationWidth: .spaces(4))
        guard !expanded.hasMaximumNestingLevelOverflow else { throw NestingLimitExceeded(code: "code") }
        guard let source = expanded.as(SourceFileSyntax.self) else { throw EngineExpansionError.unsupportedLayout }
        return source
    }

    /// The `@TLAModel` attribute of an engine model. A `@Fair` mark may stand beside it and no other attribute.
    private static func modelAttribute(of declaration: any DeclGroupSyntax) -> AttributeSyntax? {
        var model: AttributeSyntax?
        for element in declaration.attributes {
            guard case .attribute(let attribute) = element else { return nil }
            switch attribute.attributeName.as(IdentifierTypeSyntax.self)?.name.text {
            case "TLAModel" where model == nil: model = attribute
            case "Fair": continue
            default: return nil
            }
        }
        return model
    }

    /// Generates the engine model layout: imports, one top-level `@TLAModel` declaration (its `@Outputs` enum inside
    /// it), then extensions.
    package static func expandEngineModel(_ file: SourceFileSyntax, in context: BasicMacroExpansionContext,
                                          prepared: Gate.DeclarationResult? = nil,
                                          links: LinkedDeclarations = ModelSourceCompiler.standardLinks) throws -> String {
        try AuthoredSwiftSource.requireComplete(file)
        let imports = file.statements.prefix { $0.item.as(ImportDeclSyntax.self)?.attributes.isEmpty == true }
        let declarations = file.statements.dropFirst(imports.count)
        guard let original = declarations.first?.item.asProtocol(DeclGroupSyntax.self),
              original.is(StructDeclSyntax.self) || original.is(EnumDeclSyntax.self),
              let attribute = Self.modelAttribute(of: original),
              declarations.dropFirst().allSatisfy({
                  $0.item.as(ExtensionDeclSyntax.self)?.attributes.isEmpty == true
              }) else {
            throw EngineExpansionError.unsupportedLayout
        }
        let modelUses = MacroUses(names: ["TLAModel"])
        modelUses.walk(file)
        guard modelUses.occurrences == [attribute.id] else { throw EngineExpansionError.unsupportedLayout }

        func contextFor(_ node: Syntax) -> BasicMacroExpansionContext {
            BasicMacroExpansionContext(sharingWith: context, lexicalContext: node.allMacroLexicalContexts())
        }
        // A file accepted above has exactly one model. SwiftSyntax needs the surface
        // before expanding nested macros and the machine after that expansion. Split
        // one lowering into those two immutable projections with the original context.
        let memberContext = contextFor(Syntax(original))
        let detached = memberContext.detach(DeclSyntax(fromProtocol: original))
        guard let declaration = detached.asProtocol(DeclGroupSyntax.self) else { throw EngineExpansionError.unsupportedLayout }
        let checked = prepared ?? declaration.as(StructDeclSyntax.self).map {
            Gate.check(declaration: $0, shared: links.target?.imports ?? ModelSourceCompiler.standardImports)
        }
        var surface: [DeclSyntax] = []
        let members = try ModelMacro.Expansion.expandMembers(
            of: memberContext.detach(attribute), declaration: declaration,
            prepared: checked, links: links, separateSurface: { surface = $0 }, in: memberContext)
        let roles = EngineRoles(surface: surface, members: members, checked: checked)
        return try renderModel(file, declaration: original, attribute: attribute, imports: imports.count,
                               roles: roles, contextFor: contextFor)
    }

    private struct EngineRoles: Sendable {
        let surface: [DeclSyntax]
        let members: [DeclSyntax]
        let checked: Gate.DeclarationResult?
    }

    /// SwiftSyntax supplies a separate context to each callback. Keep the
    /// checked roles with that expansion, sharing the host's source map.
    private final class EngineContext: MacroExpansionContext {
        let base: BasicMacroExpansionContext
        let roles: EngineRoles

        init(_ node: Syntax, base: BasicMacroExpansionContext, roles: EngineRoles) {
            self.base = base
            self.roles = roles
            // SwiftSyntax only registers detached nodes automatically when
            // handed a BasicMacroExpansionContext directly.
            _ = base.detach(node)
        }

        var lexicalContext: [Syntax] { base.lexicalContext }

        func makeUniqueName(_ name: String) -> TokenSyntax { base.makeUniqueName(name) }

        func diagnose(_ diagnostic: Diagnostic) { base.diagnose(diagnostic) }

        func location(of node: some SyntaxProtocol, at position: PositionInSyntaxNode,
                      filePathMode: SourceLocationFilePathMode) -> AbstractSourceLocation? {
            base.location(of: node, at: position, filePathMode: filePathMode)
        }
    }

    private static func renderModel(
        _ file: SourceFileSyntax, declaration original: some DeclGroupSyntax, attribute: AttributeSyntax,
        imports: Int, roles: EngineRoles, contextFor: @escaping (Syntax) -> BasicMacroExpansionContext
    ) throws -> String {
        let indentationWidth: Trivia = .spaces(4)
        var hostMacros = macros
        hostMacros["TLAModel"] = MacroSpec(type: EngineOtherModelRoles.self, conformances: modelConformances)
        func expansionContext(_ node: Syntax) -> EngineContext {
            EngineContext(node, base: contextFor(node), roles: roles)
        }
        let expanded = file.expand(macroSpecs: hostMacros, contextGenerator: expansionContext, indentationWidth: indentationWidth)
        guard !expanded.hasMaximumNestingLevelOverflow else { throw NestingLimitExceeded(code: "code") }
        guard var sourceFile = expanded.as(SourceFileSyntax.self) else { throw EngineExpansionError.unsupportedLayout }
        if let model = original.as(StructDeclSyntax.self) {
            sourceFile = try restoreModelSyntax(in: sourceFile, model: model, members: roles.members,
                importCount: imports, authoredStatementCount: file.statements.count)
        }
        guard let rewritten = sourceFile.statements.dropFirst(imports).first?
            .item.asProtocol(DeclGroupSyntax.self) else { throw EngineExpansionError.unsupportedLayout }
        return try insertingMachine(in: sourceFile, before: rewritten.memberBlock.rightBrace,
            original: original, attribute: attribute, context: expansionContext(Syntax(original)))
    }

    private static func insertingMachine(
        in expanded: SourceFileSyntax, before brace: TokenSyntax, original: some DeclGroupSyntax,
        attribute: AttributeSyntax, context: EngineContext
    ) throws -> String {
        let indentationWidth: Trivia = .spaces(4)
        let conformances = InheritedTypeListSyntax(modelConformances.map { InheritedTypeSyntax(type: $0) })
        guard let members = expandAttachedMacro(
            definition: EngineModelMembers.self, macroRole: .member, attributeNode: context.base.detach(attribute),
            node: context.base.detach(original), parentDeclNode: nil, extendedType: nil, conformanceList: conformances,
            in: context, indentationWidth: indentationWidth
        ) else { throw EngineExpansionError.memberExpansionFailed }
        guard !members.isEmpty else { return expanded.description }

        let indentation = (original.firstToken(viewMode: .sourceAccurate)?.indentationOfLine ?? []) + indentationWidth
        let source = expanded.description.utf8
        let insertion = source.index(source.startIndex, offsetBy: brace.position.utf8Offset)
        // The member expansion already carries SwiftSyntax's formatting. Indent its nonempty lines just as
        // the stock host does, then insert it before the leading trivia of the typed closing brace.
        let suffix = brace.leadingTrivia.contains(where: \.isNewline) ? "" : "\n"
        return String(decoding: source[..<insertion], as: UTF8.self) + "\n\n"
            + indentMemberText(members, by: indentation.description) + suffix + String(decoding: source[insertion...], as: UTF8.self)
    }

    // Computed members in plain Swift need explicit types. Never put their
    // initial expressions back here. Only a genuine start constructs members.
    private static func typingMembers(in expanded: StructDeclSyntax, adding declarations: [DeclSyntax]) -> StructDeclSyntax {
        var types: [String: TypeAnnotationSyntax] = [:]
        // The target generator inserts the state fields after expanding the surface.
        // Include their checked types alongside the peer declarations already in place.
        for member in expanded.memberBlock.members.map(\.decl) + declarations {
            guard let binding = member.as(VariableDeclSyntax.self)?.bindings.first else { continue }
            types[binding.pattern.trimmedDescription] = binding.typeAnnotation
        }
        let members = expanded.memberBlock.members.map { member in
            guard var variable = member.decl.as(VariableDeclSyntax.self), var binding = variable.bindings.first,
                  binding.typeAnnotation == nil, binding.accessorBlock != nil,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.sourceIdentifierName,
                  var annotation = (types["_swiftTLAState_" + name] ?? types["_" + name])?.trimmed else { return member }
            binding.pattern.trailingTrivia = []
            if let door = annotation.type.as(MemberTypeSyntax.self), door.name.text == "LinkedDoor",
               let target = door.genericArgumentClause?.arguments.first?.argument.as(TypeSyntax.self) {
                annotation.type = target.trimmed
            }
            binding.typeAnnotation = annotation.with(\.trailingTrivia, .space)
            variable.bindings = [binding]
            return member.with(\.decl, DeclSyntax(variable))
        }
        return expanded.with(\.memberBlock.members, MemberBlockItemListSyntax(members))
    }

    private static func restoreModelSyntax(
        in source: SourceFileSyntax, model: StructDeclSyntax, members: [DeclSyntax], importCount: Int, authoredStatementCount: Int
    ) throws -> SourceFileSyntax {
        guard let expandedModel = source.statements.dropFirst(importCount).first?.item.as(StructDeclSyntax.self) else {
            throw EngineExpansionError.unsupportedLayout
        }
        func nestedTypes(in declaration: StructDeclSyntax) -> Set<String> {
            Set(declaration.memberBlock.members.compactMap {
                $0.decl.as(StructDeclSyntax.self)?.name.text ?? $0.decl.as(EnumDeclSyntax.self)?.name.text
            })
        }
        let synthesized = nestedTypes(in: expandedModel).subtracting(nestedTypes(in: model))
        // SwiftSyntax appends extension expansions after the authored statements. It can drop the
        // enclosing type from extensions of members synthesized by a member macro.
        let statements = source.statements.enumerated().map { index, statement in
            if index == importCount {
                let restored = typingMembers(in: expandedModel, adding: members)
                return statement.with(\.item, .decl(DeclSyntax(restored)))
            }
            guard index >= authoredStatementCount, let declaration = statement.item.as(ExtensionDeclSyntax.self),
                  let target = declaration.extendedType.as(IdentifierTypeSyntax.self), target.genericArgumentClause == nil,
                  synthesized.contains(target.name.text) else { return statement }
            let qualified = MemberTypeSyntax(baseType: IdentifierTypeSyntax(name: model.name.trimmed), name: target.name.trimmed)
                .with(\.leadingTrivia, target.leadingTrivia)
                .with(\.trailingTrivia, target.trailingTrivia)
            return statement.with(\.item, .decl(DeclSyntax(declaration.with(\.extendedType, TypeSyntax(qualified)))))
        }
        return source.with(\.statements, CodeBlockItemListSyntax(statements))
    }

    private struct EngineOtherModelRoles: MemberMacro, MemberAttributeMacro, ExtensionMacro {
        // State, Configuration and Action need another round of attached macros.
        // Leave the deeply nested machine for direct insertion after that round.
        static func expansion(
            of node: AttributeSyntax, providingMembersOf declaration: some DeclGroupSyntax,
            conformingTo _: [TypeSyntax], in context: some MacroExpansionContext
        ) throws -> [DeclSyntax] {
            guard let context = context as? EngineContext else { throw EngineExpansionError.unsupportedLayout }
            return try withinNestingLimit(context.roles.surface)
        }

        static func expansion(
            of node: AttributeSyntax,
            attachedTo declaration: some DeclGroupSyntax,
            providingAttributesFor member: some DeclSyntaxProtocol,
            in context: some MacroExpansionContext
        ) throws -> [AttributeSyntax] {
            try ModelMacro.expansion(of: node, attachedTo: declaration, providingAttributesFor: member, in: context)
        }

        static func expansion(
            of node: AttributeSyntax,
            attachedTo declaration: some DeclGroupSyntax,
            providingExtensionsOf type: some TypeSyntaxProtocol,
            conformingTo protocols: [TypeSyntax],
            in context: some MacroExpansionContext
        ) throws -> [ExtensionDeclSyntax] {
            guard let context = context as? EngineContext else { throw EngineExpansionError.unsupportedLayout }
            return try withinNestingLimit(ModelMacro.Expansion.expandExtensions(
                attachedTo: declaration, providingExtensionsOf: type, conformingTo: protocols, prepared: context.roles.checked))
        }
    }

    private struct EngineModelMembers: MemberMacro {
        static func expansion(
            of node: AttributeSyntax,
            providingMembersOf declaration: some DeclGroupSyntax,
            conformingTo protocols: [TypeSyntax],
            in context: some MacroExpansionContext
        ) throws -> [DeclSyntax] {
            guard let context = context as? EngineContext else { throw EngineExpansionError.unsupportedLayout }
            let members = context.roles.members
            for member in members {
                let uses = MacroUses(names: Set(macros.keys))
                uses.walk(member)
                guard uses.occurrences.isEmpty, !member.hasError else { throw EngineExpansionError.unsupportedMembers }
            }
            return members
        }
    }

    private final class MacroUses: SyntaxAnyVisitor {
        let names: Set<String>
        var occurrences: [SyntaxIdentifier] = []

        init(names: Set<String>) {
            self.names = names
            super.init(viewMode: .sourceAccurate)
        }

        override func visitAny(_ node: Syntax) -> SyntaxVisitorContinueKind {
            let name = node.as(AttributeSyntax.self)?.attributeName.as(IdentifierTypeSyntax.self)?.name.text
                ?? node.asProtocol(FreestandingMacroExpansionSyntax.self)?.macroName.text
            if let name, names.contains(name) { occurrences.append(node.id) }
            return .visitChildren
        }
    }

    private static func indentMemberText(_ text: String, by indentation: String) -> String {
        var output = ""
        var remaining = text[...]
        while let newline = remaining.firstIndex(where: \.isNewline) {
            if newline != remaining.startIndex { output += indentation }
            output += remaining[...newline]
            remaining = remaining[remaining.index(after: newline)...]
        }
        if !remaining.isEmpty {
            output += indentation
            output += remaining
        }
        return output
    }
}

private enum EngineExpansionError: Error, CustomStringConvertible {
    case unsupportedLayout, unsupportedMembers, memberExpansionFailed
    case duplicateDeclaration(String), expansion(String)

    var description: String {
        switch self {
        case .expansion(let message): message
        case .duplicateDeclaration(let name): "Multiple engine declarations named \(name)."
        case .unsupportedLayout: "Expected imports, one top-level @TLAModel, and optional extensions."
        case .unsupportedMembers: "The generated model members contain invalid syntax or require another macro expansion."
        case .memberExpansionFailed: "The attached model member expansion failed."
        }
    }
}

/// Generated code that nests deeper than SwiftParser's default nesting limit, which swift-syntax sets to 20 levels when
/// it is built for debug and 256 when it is built for release. The compiler parses an expansion with its own parser and
/// has no such limit. Past it, SwiftParser keeps the rest of the text as one run of unexpected tokens, and
/// `expand(macroSpecs:)`'s attribute pass rewrites that run one token at a time, copying the run for each token:
/// minutes and gigabytes for one model. So this host stops before the reparse.
package struct NestingLimitExceeded: Error, CustomStringConvertible {
    package let code: String

    package init(code: String) {
        self.code = code
    }

    package var description: String {
        "The model is valid: the compiler's macro plugin expands it. Only this host is limited: the generated \(code) "
            + "nests deeper than SwiftParser's default nesting limit (20 levels when swift-syntax is built for debug, "
            + "256 for release), and swift-syntax's `expand(macroSpecs:)` parses each expansion again with that limit. "
            + "Build swifttla-generate with `-c release`."
    }
}

/// `expansions` unchanged, or `NestingLimitExceeded` when one of them would overflow the reparse.
package func withinNestingLimit<Node: SyntaxProtocol>(_ expansions: [Node]) throws -> [Node] {
    for expansion in expansions where Parser.parse(source: expansion.description).hasMaximumNestingLevelOverflow {
        let name = expansion.as(DeclSyntax.self)?.asProtocol((any NamedDeclSyntax).self)?.name.text
        throw NestingLimitExceeded(code: name.map { "declaration `\($0)`" } ?? "\(expansion.kind)")
    }
    return expansions
}
