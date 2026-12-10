import SwiftTLA

extension NativeSwiftEmitter {
    /// Keep predicate trees shallow in generated Swift while preserving lazy operands.
    mutating func booleanExpression(
        _ root: CompiledExpression, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> String {
        let statements = try booleanStatements(root, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
        return "(try { () throws -> \(nativeBoolType) in\n\(statements.joined(separator: "\n"))\n}())"
    }

    mutating func booleanStatements(
        _ root: CompiledExpression, state: String, substitutions: [BinderID: String],
        activeFunctions: Set<ResolvedFunctionID>
    ) throws -> [String] {
        var pending = [root]
        var declarations: [String] = []
        var emitted: Set<CompiledExpression> = []
        while let id = pending.popLast() {
            guard emitted.insert(id).inserted else { continue }
            let node = id
            let body: String
            switch node.operation {
            case .and, .or:
                let left = node.children[0]
                let right = node.children[1]
                // Swift's `&&` and `||` evaluate the left operand first and the right one only when it
                // decides the result; an operand's error propagates. That is `booleanAnd` and `booleanOr`.
                let operation = if case .and = node.operation { "&&" } else { "||" }
                body = "return try _predicate\(ordinal(for: left))() \(operation) _predicate\(ordinal(for: right))()"
                pending.append(contentsOf: [right, left])
            case .ifThenElse where node.resultType == .bool:
                let condition = node.children[0]
                let yes = node.children[1]
                let no = node.children[2]
                // The condition first, then the selected branch only, as `booleanIf`.
                body = "return try _predicate\(ordinal(for: condition))() ? _predicate\(ordinal(for: yes))() : _predicate\(ordinal(for: no))()"
                pending.append(contentsOf: [no, yes, condition])
            case .not:
                let child = node.children[0]
                body = "return try !_predicate\(ordinal(for: child))()"
                pending.append(child)
            default:
                let value = try expression(id, state: state, substitutions: substitutions, activeFunctions: activeFunctions)
                body = "return \(value)"
            }
            declarations.append("""
            func _predicate\(ordinal(for: id))() throws -> \(nativeBoolType) {
                \(body)
            }
            """)
        }
        declarations.append("return try _predicate\(ordinal(for: root))()")
        return declarations
    }
}
