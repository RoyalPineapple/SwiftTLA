import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLADeclarationExpansion

// Swift resolves these entry points by their plugin module and type name.
public struct FiniteEnumMacro: FiniteEnumExpansion {}
public struct ValueEnumMacro: ValueEnumExpansion {}
public struct RecordValueMacro: RecordValueExpansion {}
public struct VariantValueMacro: VariantValueExpansion {}
public struct SharedTypeMacro: SharedTypeExpansion {}
public struct LibraryMacro: LibraryExpansion {}

@main
struct SwiftTLADeclarationPlugin: CompilerPlugin {
    let providingMacros: [Macro.Type] = [
        LibraryMacro.self,
        FiniteEnumMacro.self,
        ValueEnumMacro.self,
        RecordValueMacro.self,
        VariantValueMacro.self,
        SharedTypeMacro.self
    ]
}
