// ONE authored file: the library, and (only when built as the plugin) the plugin's entry point.
// The library target compiles it for the app. The plugin target compiles the same file, through a
// symbolic link, for the compiler, with TLA_MODEL_PLUGIN defined.
import ProbeKit

@TLALibrary
public enum Inventory {
    public static func total(_ items: [Int]) -> Int { items.reduce(0, +) }
}

#if TLA_MODEL_PLUGIN
import ProbeExpansion
import SwiftCompilerPlugin
import SwiftSyntaxMacros

@main @TLAModelPlugin(Inventory.self)
struct InventoryPlugin {}
#endif
