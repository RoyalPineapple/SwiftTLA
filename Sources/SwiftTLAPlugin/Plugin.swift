import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

// The compiler finds a macro by plugin module and type name, so the types are declared here.
// Their implementations are in SwiftTLAModelExpansion, shared with swifttla-generate.
public struct ModelMacro: ModelExpansion {
    public static var linked: [any TLALinked.Type] { TLAStandardLibrary.linked }
}
public struct AuthoredConfigurationMacro: AuthoredConfigurationExpansion {}
public struct ConfigurationDomainMacro: ConfigurationDomainExpansion {}
public struct AuthoredStateMacro: AuthoredStateExpansion {}
public struct FormalNameMacro: FormalNameExpansion {}
public struct EffectsMacro: EffectsExpansion {}
public struct FiniteEnumMacro: FiniteEnumExpansion {}
public struct ValueEnumMacro: ValueEnumExpansion {}
public struct RecordValueMacro: RecordValueExpansion {}
public struct VariantValueMacro: VariantValueExpansion {}
public struct SpecExpressionMacro: SpecExpressionExpansion {}
public struct SharedTypeMacro: SharedTypeExpansion {}
public struct LibraryMacro: LibraryExpansion {}

@main
struct SwiftTLAPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        ModelMacro.self,
        AuthoredConfigurationMacro.self,
        ConfigurationDomainMacro.self,
        AuthoredStateMacro.self,
        FormalNameMacro.self,
        EffectsMacro.self,
        FiniteEnumMacro.self,
        ValueEnumMacro.self,
        RecordValueMacro.self,
        VariantValueMacro.self,
        SpecExpressionMacro.self,
        SharedTypeMacro.self,
        LibraryMacro.self
    ]
}
