@attached(member, names: named(linkedDeclarationCount))
macro GeneratedModel() = #externalMacro(module: "GeneratedPlugin", type: "CacheModelsPlugin.Model")

@GeneratedModel
enum UsesGeneratedPlugin {}

print("linked declarations seen by the generated plugin:", UsesGeneratedPlugin.linkedDeclarationCount)
