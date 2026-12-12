import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

// The compiler finds a macro by plugin module and type name, so the types are declared here.
// Their implementations are in SwiftTLAModelExpansion, shared with swifttla-generate.
public struct ModelMacro: ModelExpansion {
    public static var linked: [any TLALinked.Type] { standardLinkedDeclarations }
}
public struct AuthoredConfigurationMacro: AuthoredConfigurationExpansion {}
public struct ConfigurationDomainMacro: ConfigurationDomainExpansion {}
public struct AuthoredStateMacro: AuthoredStateExpansion {}
public struct FormalNameMacro: FormalNameExpansion {}
public struct EffectsMacro: EffectsExpansion {}
public struct SpecExpressionMacro: SpecExpressionExpansion {}

@main
struct SwiftTLAModelPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        ModelMacro.self,
        AuthoredConfigurationMacro.self,
        ConfigurationDomainMacro.self,
        AuthoredStateMacro.self,
        FormalNameMacro.self,
        EffectsMacro.self,
        SpecExpressionMacro.self
    ]
}
