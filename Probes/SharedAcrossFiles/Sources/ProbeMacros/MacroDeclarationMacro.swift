import SwiftSyntax
import SwiftSyntaxMacros

/// Probe: can a macro write the model module's `macro TLAModel() = #externalMacro(...)` line?
public struct MacroDeclarationMacro: DeclarationMacro {
    public static func expansion(
        of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext
    ) throws -> [DeclSyntax] {
        ["@attached(member, names: arbitrary) macro TLAModel() = #externalMacro(module: \"GeneratedPlugin\", type: \"CacheModelsPlugin.Model\")"]
    }
}
