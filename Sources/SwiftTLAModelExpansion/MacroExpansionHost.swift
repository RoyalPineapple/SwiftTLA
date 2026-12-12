import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftTLA

/// The macros a host outside the compiler expands: swifttla-generate, and tests that compare its output with the
/// macro plugin's and `CompiledModel`'s. Each host gives every macro the declarations that enclose it
/// (`allMacroLexicalContexts()`), as the compiler does.
///
/// The table repeats the names, roles and conformances declared in `Sources/SwiftTLAMacros/Macros.swift`.
package enum MacroExpansionHost {
    // The same one-line macro types the compiler plugin declares.
    package struct ModelMacro: ModelExpansion {
        package static var linked: [any TLALinked.Type] { TLAStandardLibrary.linked }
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
        "TLAShared": MacroSpec(type: SharedTypeMacro.self, conformances: ["TLALinked", "FiniteTLAValueDomain", "_GeneratedRecordValue"])
    ]
}
