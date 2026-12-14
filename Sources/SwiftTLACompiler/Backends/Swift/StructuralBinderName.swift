import SwiftSyntax
import SwiftTLA

/// The decoder that names a compiler-generated binder. A node can carry binders of more than one
/// family, so the family keeps their names apart.
enum StructuralBinderFamily: String {
    /// A binder introduced by the expression decoder.
    case expression = "e"
    /// A binder introduced by the algorithm statement decoder.
    case statement = "s"
    /// A formal parameter of a statement macro.
    case statementMacro = "m"
}

/// Names a binder the compiler introduces for `node` from the node's place in the model's syntax
/// tree, so that the name is a function of the model's structure alone.
///
/// The name is `__binder_<path>_<family><ordinal>`. `<path>` lists, from the model down to `node`,
/// the index of each node among its parent's children in source order, joined by `_`. The model
/// is the outermost type declaration that encloses `node`, or the tree's root when none does.
/// `<family>` is the decoder's letter and `<ordinal>` tells apart the binders one decoder
/// introduces for one node.
///
/// - Comments and whitespace are trivia on tokens, not nodes, so they change no index.
/// - The path starts at the model, so what lies outside it in the file changes nothing, and a
///   model detached from its file gets the same names.
/// - Distinct nodes have distinct paths, and the family and ordinal end the name with a letter
///   after the all-digit path components, so distinct (node, family, ordinal) give distinct names.
/// - An edit inside the model renames only binders whose path passes through a parent whose
///   children before them were added or removed.
func structuralBinderName(
    _ family: StructuralBinderFamily, of node: some SyntaxProtocol, ordinal: Int = 0
) -> String {
    (["__binder"] + structuralPath(of: node).map(String.init) + ["\(family.rawValue)\(ordinal)"])
        .joined(separator: "_")
}

/// The index of each node among its parent's children in source order, from the model down to
/// `node`. The model is the outermost type declaration that encloses `node`, or the tree's root
/// when none does. Trivia is not a node, so comments and whitespace change no index.
func structuralPath(of node: some SyntaxProtocol) -> [Int] {
    var ancestors = [Syntax(node)]
    while let parent = ancestors[ancestors.count - 1].parent { ancestors.append(parent) }
    let model = ancestors.lastIndex { $0.isProtocol(DeclGroupSyntax.self) } ?? ancestors.count - 1
    return stride(from: model - 1, through: 0, by: -1).map { depth in
        let child = ancestors[depth]
        return ancestors[depth + 1].children(viewMode: .sourceAccurate).enumerated()
            .first { $0.element.id == child.id }?.offset ?? 0
    }
}
