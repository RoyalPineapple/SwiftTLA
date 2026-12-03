import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLAModelExpansion
import UpstreamFormalModules

struct ImportedModelMacro: ModelExpansion {
    static let formalModules = UpstreamFormalModules.providers
}

@main
struct UpstreamModelPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [ImportedModelMacro.self]
}
