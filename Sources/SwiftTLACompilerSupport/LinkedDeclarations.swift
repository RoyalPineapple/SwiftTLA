import SwiftTLA

/// What a model plugin links, read once from its linked list (`ModelExpansion.linked`): the formal modules a model
/// imports by Swift name.
package struct LinkedDeclarations: Sendable {
    package let modules: [String: TLASpec]

    package init(_ linked: [any TLALinked.Type]) {
        var modules: [String: TLASpec] = [:]
        for entry in linked {
            switch entry.tlaLinkage {
            case .formalModule(let module):
                if modules[entry.tlaSwiftName] == nil { modules[entry.tlaSwiftName] = module }
            case .source:
                continue
            }
        }
        self.modules = modules
    }
}
