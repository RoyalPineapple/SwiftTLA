import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

// The compiler finds a macro by plugin module and type name, so the types are declared here.
// Their implementations are in SwiftTLAModelExpansion, shared with swifttla-generate.
public struct ModelMacro: ModelExpansion {
    public static var linked: [any TLALinked.Type] { engineLinkedDeclarations }
}
public struct AuthoredConfigurationMacro: AuthoredConfigurationExpansion {}
public struct ConfigurationDomainMacro: ConfigurationDomainExpansion {}
public struct AuthoredStateMacro: AuthoredStateExpansion {}
public struct FormalNameMacro: FormalNameExpansion {}
public struct ProcessMacro: ProcessExpansion {}
public struct ProcessWitnessMacro: ProcessWitnessExpansion {}
public struct LinkedMacro: LinkedExpansion {}
public struct OwnedMacro: OwnedExpansion {}
public struct ServiceMacro: ServiceExpansion {}
public struct WhenMacro: WhenExpansion {}
public struct OneOfMacro: OneOfExpansion {}
public struct AnyOfMacro: AnyOfExpansion {}
public struct ChooseMacro: ChooseExpansion {}

@main
struct SwiftTLAModelPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        ModelMacro.self,
        AuthoredConfigurationMacro.self,
        ConfigurationDomainMacro.self,
        AuthoredStateMacro.self,
        FormalNameMacro.self,
        ProcessMacro.self,
        ProcessWitnessMacro.self,
        LinkedMacro.self,
        OwnedMacro.self,
        ServiceMacro.self,
        WhenMacro.self,
        OneOfMacro.self,
        AnyOfMacro.self,
        ChooseMacro.self
    ]
}
