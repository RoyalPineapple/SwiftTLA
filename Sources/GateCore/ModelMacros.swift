import SwiftParser
import SwiftSyntax

/// A target may give its model macro any Swift name. Follow #externalMacro to the nested
/// ModelMacro that @TLAModelPlugin supplies in a direct dependency. A similar name is not enough.
struct ModelMacros {
    private var plugins: [String: Set<String>] = [:]
    private(set) var names = Gate.builtInModels

    mutating func registerPlugins(in tree: SourceFileSyntax, module: String) {
        guard !tree.hasError else { return }
        for item in tree.statements {
            guard let plugin = item.item.as(StructDeclSyntax.self),
                  plugin.attributes.has("main"), plugin.attributes.has("TLAModelPlugin") else { continue }
            plugins[module, default: []].insert(plugin.name.text + ".ModelMacro")
        }
    }

    mutating func registerMacros(in tree: SourceFileSyntax) {
        for item in tree.statements {
            guard let macro = item.item.as(MacroDeclSyntax.self),
                  let definition = macro.definition?.value.as(MacroExpansionExprSyntax.self),
                  definition.macroName.text == "externalMacro", definition.arguments.count == 2,
                  let first = definition.arguments.first, first.label?.text == "module",
                  let module = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  let last = definition.arguments.last, last.label?.text == "type",
                  let type = last.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  plugins[module]?.contains(type) == true else { continue }
            names.insert(macro.name.text)
        }
    }
}
