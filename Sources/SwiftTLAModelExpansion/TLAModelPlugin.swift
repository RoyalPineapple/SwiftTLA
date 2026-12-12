import SwiftCompilerPlugin

/// Writes a model plugin for models that name declarations from other modules:
///
/// ```swift
/// @main @TLAModelPlugin(CacheState.self, Node.self)
/// struct CacheModelsPlugin {}
/// ```
///
/// The plugin links SwiftTLA's standard modules and the listed declarations. Its nested `ModelMacro` expands the
/// models of a module that declares `macro Model() = #externalMacro(module: "CacheModelsPlugin",
/// type: "CacheModelsPlugin.ModelMacro")`.
@attached(member, names: named(ModelMacro), named(providingMacros))
@attached(extension, conformances: CompilerPlugin)
public macro TLAModelPlugin(_ linked: Any.Type...) = #externalMacro(module: "SwiftTLAModelPluginMacro", type: "ModelPluginMacro")
