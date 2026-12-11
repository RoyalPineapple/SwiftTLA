import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftTLA

/// Expands SwiftTLA macros outside the compiler: swifttla-generate, and tests that compare its output with the
/// macro plugin's and `CompiledModel`'s.
///
/// The table repeats the names, roles and conformances declared in `Sources/SwiftTLAMacros/Macros.swift`.
package enum MacroExpansionHost {
    // The same one-line macro types the compiler plugin declares.
    package struct ModelMacro: ModelExpansion {
        package static let formalModules: [String: TLASpec] = [:]
    }
    package struct AuthoredConfigurationMacro: AuthoredConfigurationExpansion {}
    package struct ConfigurationDomainMacro: ConfigurationDomainExpansion {}
    package struct AuthoredStateMacro: AuthoredStateExpansion {}
    package struct FormalNameMacro: FormalNameExpansion {}
    package struct EffectsMacro: EffectsExpansion {}
    package struct FiniteEnumMacro: FiniteEnumExpansion {}
    package struct ValueEnumMacro: ValueEnumExpansion {}
    package struct RecordValueMacro: RecordValueExpansion {}
    package struct SpecExpressionMacro: SpecExpressionExpansion {}

    package static let macros: [String: MacroSpec] = [
        "TLAModel": MacroSpec(type: ModelMacro.self,
                              conformances: ["ModelDefinition", "StateMachine", "ConfiguredGeneratedModel"]),
        "_TLAActionPayloads": MacroSpec(type: ModelMacro.self),
        "_TLAFiniteEnum": MacroSpec(type: FiniteEnumMacro.self, conformances: ["FiniteTLAValueDomain"]),
        "_TLAValueEnum": MacroSpec(type: ValueEnumMacro.self),
        "_TLARecordValue": MacroSpec(type: RecordValueMacro.self, conformances: ["_GeneratedRecordValue"]),
        "_TLAState": MacroSpec(type: AuthoredStateMacro.self, conformances: ["_AuthoredModelState"]),
        "_TLAConfiguration": MacroSpec(type: AuthoredConfigurationMacro.self, conformances: ["_AuthoredConfiguration"]),
        "TLAName": MacroSpec(type: FormalNameMacro.self),
        "TLADomain": MacroSpec(type: ConfigurationDomainMacro.self),
        "TLAEffects": MacroSpec(type: EffectsMacro.self),
        "spec": MacroSpec(type: SpecExpressionMacro.self)
    ]

    /// Expands every SwiftTLA macro in `file` and returns the expanded text with the error messages.
    ///
    /// The host knows the file by `filePath`, which an authored arm's location names, and names unique identifiers
    /// with `uniqueNamePrefix`, which must not reach the generated text: the compiler's host names them with its own
    /// mangling. Each macro sees the declarations that enclose it, as it does in the compiler.
    package static func expand(_ file: SourceFileSyntax, filePath: String, moduleName: String = "SwiftTLA",
                               uniqueNamePrefix: String = "__macro_local_") -> (source: String, errors: [String]) {
        let context = BasicMacroExpansionContext(expansionDiscriminator: uniqueNamePrefix,
            sourceFiles: [file: .init(moduleName: moduleName, fullFilePath: filePath)])
        let expanded = file.expand(macroSpecs: macros, contextGenerator: { node in
            BasicMacroExpansionContext(sharingWith: context, lexicalContext: node.allMacroLexicalContexts())
        }, indentationWidth: .spaces(4))
        let errors = context.diagnostics.filter { $0.diagMessage.severity == .error }.map(\.message)
        return (expanded.description, errors)
    }
}
