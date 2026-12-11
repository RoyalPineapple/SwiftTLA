import OneFileLibrary

@attached(member, names: named(linkedDeclarationCount))
macro InventoryModel() = #externalMacro(module: "OneFilePlugin", type: "InventoryPlugin.Model")

@InventoryModel
enum Shelf {}

print("plugin from the same file links", Shelf.linkedDeclarationCount, "declaration; library total:", Inventory.total([1, 2, 3]))
