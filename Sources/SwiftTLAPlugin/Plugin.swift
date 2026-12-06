import SwiftCompilerPlugin
import SwiftSyntaxMacros

@main
struct SwiftTLAPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        ModelMacro.self,
        AuthoredStateMacro.self,
        StateFieldNameMacro.self,
        FiniteEnumMacro.self,
        ValueEnumMacro.self,
        RecordValueMacro.self,
        TupleValueMacro.self,
        EffectsMacro.self,
        SpecExpressionMacro.self
    ]
}
