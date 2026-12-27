import SwiftBasicFormat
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
        "ModelDefinition", "StateMachine", "ConfiguredGeneratedModel", "SystemMemberModel", "AssumptionModel",
        "_SaysOutputs", "_LinkedModel", "_LinkedComposable", "SwiftTLA.Model", "_HeldFields"
    ]

    // The same one-line macro types the compiler plugin declares, except the model macro, which checks the nesting.
    package struct ModelMacro: MemberMacro, MemberAttributeMacro, ExtensionMacro {
        fileprivate struct Expansion: ModelExpansion {
            static var linked: [any TLALinked.Type] { engineLinkedDeclarations }
        }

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
    package struct AuthoredStateMacro: AuthoredStateExpansion {}
    package struct FormalNameMacro: FormalNameExpansion {}
    package struct ProcessMacro: ProcessExpansion {}
    package struct ProcessWitnessMacro: ProcessWitnessExpansion {}
    package struct LinkedMacro: LinkedExpansion {}
    package struct OwnedMacro: OwnedExpansion {}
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
        "_TLAState": MacroSpec(type: AuthoredStateMacro.self, conformances: ["_AuthoredModelState"]),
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
            "TLALinked", "CaseIterable", "FiniteTLAValueDomain", "FormalCollectionElement", "_ModelValueEnum", "_GeneratedRecordValue",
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
        let current = target.isEmpty ? nil : try sourceDeclarations(in: target)
        return try LinkedDeclarations.$sourceDeclarations.withValue(current) {
            try Gate.$linkedShared.withValue(LinkedDeclarations(engineLinkedDeclarations).gateSourceTexts) {
                try isLinkedDeclarations(file) ? expandDeclarations(file, in: context).description : expandEngineModel(file, in: context)
            }
        }
    }

    /// Read the target's declarations in exactly the form their macros would link.
    private static func sourceDeclarations(in files: [SourceFileSyntax]) throws -> [String: TLALinkage] {
        var found: [String: TLALinkage] = [:]
        for case let declaration? in files.flatMap(\.statements).map({ $0.item.asProtocol(DeclGroupSyntax.self) }) {
            guard let kind = linkedAttribute(of: declaration),
                  let name = declaration.asProtocol(NamedDeclSyntax.self)?.name.sourceIdentifierName else { continue }
            guard found[name] == nil else { throw EngineExpansionError.duplicateDeclaration(name) }
            if kind == "TLALibrary" {
                guard let library = declaration.as(EnumDeclSyntax.self) else { throw EngineExpansionError.unsupportedLayout }
                found[name] = .librarySource(librarySource(of: library))
            } else {
                found[name] = .source(sharedSource(of: declaration))
            }
        }
        return found
    }

    /// `TLAShared` or `TLALibrary` when that is the declaration's attribute.
    private static func linkedAttribute(of declaration: some DeclGroupSyntax) -> String? {
        declaration.attributes.lazy.compactMap { $0.as(AttributeSyntax.self)?.attributeName.as(IdentifierTypeSyntax.self)?.name.text }
            .first { ["TLAShared", "TLALibrary"].contains($0) }
    }

    /// The runtime file that lists every `@TLAShared` type and `@TLALibrary` enum of the engine models' target, which the
    /// built-in model plugin links (`engineLinkedDeclarations`), so a new shared type needs no list written by hand.
    package static func linkedDeclarationsSource(of files: [(name: String, file: SourceFileSyntax)]) -> String {
        let names = files.flatMap { $0.file.statements }.compactMap { statement -> String? in
            guard let declaration = statement.item.asProtocol(DeclGroupSyntax.self), linkedAttribute(of: declaration) != nil else { return nil }
            return declaration.asProtocol(NamedDeclSyntax.self)?.name.text
        }
        return """
            // Generated by swifttla-generate from the shared declarations of Sources/EngineModels. Do not edit.

            /// The engine models' `@TLAShared` types and `@TLALibrary` enums, which the built-in model plugin links.
            package var engineSharedDeclarations: [any TLALinked.Type] {
                [\(names.map { $0 + ".self" }.joined(separator: ", "))]
            }

            """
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
        let expanded = file.expand(macroSpecs: macros, contextGenerator: { node in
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
    package static func expandEngineModel(_ file: SourceFileSyntax, in context: BasicMacroExpansionContext) throws -> String {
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
        let indentationWidth: Trivia = .spaces(4)
        var hostMacros = macros
        hostMacros["TLAModel"] = MacroSpec(type: EngineOtherModelRoles.self, conformances: modelConformances)
        let expanded = file.expand(macroSpecs: hostMacros, contextGenerator: contextFor, indentationWidth: indentationWidth)
        guard !expanded.hasMaximumNestingLevelOverflow else { throw NestingLimitExceeded(code: "code") }
        guard var sourceFile = expanded.as(SourceFileSyntax.self) else { throw EngineExpansionError.unsupportedLayout }
        if let model = original.as(StructDeclSyntax.self) {
            sourceFile = try restoreModelSyntax(in: sourceFile, model: model,
                importCount: imports.count, authoredStatementCount: file.statements.count)
        }
        guard let rewritten = sourceFile.statements.dropFirst(imports.count).first?
            .item.asProtocol(DeclGroupSyntax.self) else { throw EngineExpansionError.unsupportedLayout }
        return try insertingMachine(in: sourceFile, before: rewritten.memberBlock.rightBrace,
            original: original, attribute: attribute, contextFor: contextFor)
    }

    private static func insertingMachine(
        in expanded: SourceFileSyntax, before brace: TokenSyntax, original: some DeclGroupSyntax,
        attribute: AttributeSyntax, contextFor: (Syntax) -> BasicMacroExpansionContext
    ) throws -> String {
        let indentationWidth: Trivia = .spaces(4)
        let memberContext = contextFor(Syntax(original))
        let conformances = InheritedTypeListSyntax(modelConformances.map { InheritedTypeSyntax(type: $0) })
        guard let members = expandAttachedMacro(
            definition: EngineModelMembers.self, macroRole: .member, attributeNode: memberContext.detach(attribute),
            node: memberContext.detach(original), parentDeclNode: nil, extendedType: nil, conformanceList: conformances,
            in: memberContext, indentationWidth: indentationWidth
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

    // SwiftSyntax removes a binding's initializer when a macro supplies get/set. A member
    // with an init accessor still needs that value, including in the model's loading init.
    // Plain Swift also needs an explicit type on the expanded computed property.
    private static func restoringMemberDefaults(in expanded: StructDeclSyntax, from original: StructDeclSyntax) -> StructDeclSyntax {
        var defaults: [String: InitializerClauseSyntax] = [:]
        for member in original.memberBlock.members {
            guard let binding = member.decl.as(VariableDeclSyntax.self)?.bindings.first,
                  let initializer = binding.initializer else { continue }
            defaults[binding.pattern.trimmedDescription] = initializer
        }
        var types: [String: TypeAnnotationSyntax] = [:]
        for member in expanded.memberBlock.members {
            guard let binding = member.decl.as(VariableDeclSyntax.self)?.bindings.first else { continue }
            types[binding.pattern.trimmedDescription] = binding.typeAnnotation
        }
        let members = expanded.memberBlock.members.map { member in
            guard var variable = member.decl.as(VariableDeclSyntax.self), var binding = variable.bindings.first,
                  binding.initializer == nil, case .accessors(let accessors) = binding.accessorBlock?.accessors,
                  accessors.contains(where: { $0.accessorSpecifier.text == "init" }),
                  let initializer = defaults[binding.pattern.trimmedDescription] else { return member }
            if binding.typeAnnotation == nil, let type = types["_" + binding.pattern.trimmedDescription] {
                binding.pattern.trailingTrivia = []
                var annotation = type.trimmed
                // The linked storage is a door. The authored property and its init accessor take the member itself.
                if let door = annotation.type.as(MemberTypeSyntax.self), door.name.text == "LinkedDoor",
                   let target = door.genericArgumentClause?.arguments.first?.argument.as(TypeSyntax.self) {
                    annotation.type = target.trimmed
                }
                binding.typeAnnotation = annotation.with(\.trailingTrivia, .space)
            }
            binding.initializer = initializer.trimmed.with(\.trailingTrivia, .space)
            variable.bindings = [binding]
            return member.with(\.decl, DeclSyntax(variable))
        }
        return expanded.with(\.memberBlock.members, MemberBlockItemListSyntax(members))
    }

    private static func restoreModelSyntax(
        in source: SourceFileSyntax, model: StructDeclSyntax, importCount: Int, authoredStatementCount: Int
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
                let restored = restoringMemberDefaults(in: expandedModel, from: model)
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
            try withinNestingLimit(ModelMacro.Expansion.structModelDeclarations(declaration))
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
            try ModelMacro.expansion(of: node, attachedTo: declaration, providingExtensionsOf: type, conformingTo: protocols, in: context)
        }
    }

    private struct EngineModelMembers: MemberMacro {
        static func expansion(
            of node: AttributeSyntax,
            providingMembersOf declaration: some DeclGroupSyntax,
            conformingTo protocols: [TypeSyntax],
            in context: some MacroExpansionContext
        ) throws -> [DeclSyntax] {
            let members = try ModelMacro.Expansion.expandMembers(
                of: node, declaration: declaration, includeSurface: false, in: context)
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
    case duplicateDeclaration(String)

    var description: String {
        switch self {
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
