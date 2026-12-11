import SwiftCompilerPlugin
import SwiftSyntaxMacros

@main
struct ProbeMacrosPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [SourceCarryingMacro.self, SignatureOnlyModelMacro.self, PluginBoilerplateMacro.self, MacroDeclarationMacro.self]
}
