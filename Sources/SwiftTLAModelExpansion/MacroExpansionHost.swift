import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftTLADeclarationExpansion
import SwiftTLA

/// The macros a host outside the compiler expands: swifttla-generate, and tests that compare its output with the
/// macro plugin's and `CompiledModel`'s. Each host gives every macro the declarations that enclose it
/// (`allMacroLexicalContexts()`), as the compiler does.
///
/// The table repeats the names, roles and conformances declared by `SwiftTLADeclarations` and `SwiftTLAMacros`.
/// (`MacroTableAgreementTests` checks that they agree).
///
/// One difference from the plugin, which this host cannot avoid: swift-syntax's `expand(macroSpecs:)` turns each
/// expansion's text back into syntax with SwiftParser's default nesting limit, and offers no way to raise it. So the
/// model macro stops before that reparse when its code nests deeper (`NestingLimitExceeded`).
package enum MacroExpansionHost {
    // The same one-line macro types the compiler plugin declares, except the model macro, which checks the nesting.
    package struct ModelMacro: MemberMacro, MemberAttributeMacro, ExtensionMacro {
        private struct Expansion: ModelExpansion {
            static var linked: [any TLALinked.Type] { standardLinkedDeclarations }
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
    package struct EffectsMacro: EffectsExpansion {}
    package struct FiniteEnumMacro: FiniteEnumExpansion {}
    package struct ValueEnumMacro: ValueEnumExpansion {}
    package struct RecordValueMacro: RecordValueExpansion {}
    package struct VariantValueMacro: VariantValueExpansion {}
    package struct SpecExpressionMacro: SpecExpressionExpansion {}
    package struct SharedTypeMacro: SharedTypeExpansion {}
    package struct LibraryMacro: LibraryExpansion {}

    package static let macros: [String: MacroSpec] = [
        "TLAModel": MacroSpec(type: ModelMacro.self,
                              conformances: ["ModelDefinition", "StateMachine", "ConfiguredGeneratedModel"]),
        "_TLAActionPayloads": MacroSpec(type: ModelMacro.self),
        "_TLAFiniteEnum": MacroSpec(type: FiniteEnumMacro.self, conformances: ["FiniteTLAValueDomain"]),
        "_TLAValueEnum": MacroSpec(type: ValueEnumMacro.self),
        "_TLARecordValue": MacroSpec(type: RecordValueMacro.self, conformances: ["_GeneratedRecordValue"]),
        "_TLAVariantValue": MacroSpec(type: VariantValueMacro.self, conformances: ["TLAValueType"]),
        "_TLAState": MacroSpec(type: AuthoredStateMacro.self, conformances: ["_AuthoredModelState"]),
        "_TLAConfiguration": MacroSpec(type: AuthoredConfigurationMacro.self, conformances: ["_AuthoredConfiguration"]),
        "TLAName": MacroSpec(type: FormalNameMacro.self),
        "TLADomain": MacroSpec(type: ConfigurationDomainMacro.self),
        "TLAEffects": MacroSpec(type: EffectsMacro.self),
        "spec": MacroSpec(type: SpecExpressionMacro.self),
        "TLAShared": MacroSpec(type: SharedTypeMacro.self, conformances: ["TLALinked", "FiniteTLAValueDomain", "_GeneratedRecordValue"]),
        "TLALibrary": MacroSpec(type: LibraryMacro.self, conformances: ["TLALinked"])
    ]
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
