/// A repeated tuple is a complete cycle check only if each changing argument comes from
/// a finite family. A fixed map, for example, supplies a finite set of child nodes even
/// when the selected key changes. An array literal has a fixed length, unlike appending.
extension Expr {
    func finiteTraversal(
        root: Expr, fixed: Set<Int>, helper: (Int) -> Model.Helper?, path: Set<Int>, locals: Set<LocalID> = []
    ) -> Bool {
        func finite(_ expression: Expr) -> Bool {
            expression.finiteTraversal(root: root, fixed: fixed, helper: helper, path: path, locals: locals)
        }
        switch kind {
        case .field, .constant, .setting, .bool, .int, .string: return true
        case .parameter(let id): return fixed.contains(id.index)
        case .conditional(_, let yes, let no): return finite(yes) && finite(no)
        case .binding(_, _, let body): return finite(body)
        case .local(let local):
            guard !locals.contains(local), let value = root.binding(of: local) else { return false }
            return value.finiteTraversal(root: root, fixed: fixed, helper: helper, path: path, locals: locals.union([local]))
        case .caseField(let source, _, _), .recordField(let source, _): return finite(source)
        case .apply(.arraySubscript, let parts), .apply(.dictValue, let parts): return finite(parts[0])
        case .arrayLiteral(let items): return items.allSatisfy { $0.type.fixedWidth || finite($0) }
        case .call(let id, let arguments):
            guard !path.contains(id.index), let body = helper(id.index)?.value else { return false }
            let supplied = Set(arguments.indices.filter { finite(arguments[$0]) })
            return body.finiteTraversal(root: body, fixed: supplied, helper: helper, path: path.union([id.index]))
        default: return false
        }
    }

    private func binding(of local: LocalID) -> Expr? {
        if case .binding(local, let value, _) = kind { return value }
        for child in children {
            if let value = child.binding(of: local) { return value }
        }
        return nil
    }
}

extension ModelType {
    /// Values of fixed width have a finite representation. Strings, arrays, indirect
    /// cases and other unbounded structures require a separate bound.
    var fixedWidth: Bool {
        switch self {
        case .bool, .int: true
        case .enumeration(let family): family.cases.allSatisfy { $0.fields.allSatisfy { $0.type.fixedWidth } }
        default: false
        }
    }
}
