import SwiftTLA

/// A function literal that changes one key of a dictionary.
struct DictionaryKeyChange {
    let function: IRExpr
    let key: IRExpr
    /// The value the key maps to afterwards; nil when the key is removed.
    let value: IRExpr?
}

extension IRExpr {
    /// `updatingValue(_:forKey:)` lowers to `[x \in DOMAIN f \union {k} |-> IF x = k THEN v ELSE f[x]]` and
    /// `removingValue(forKey:)` to `[x \in DOMAIN f \ {k} |-> f[x]]`. Any literal of either shape has that meaning.
    var dictionaryKeyChange: DictionaryKeyChange? {
        guard case .functionLiteral(let entry) = operation, case .dictionary(let keyType, let valueType) = resultType,
              children.count == 2, children[0].children.count == 2 else { return nil }
        let domain = children[0].children[0], member = children[0].children[1], body = children[1]
        guard domain.operation == .domain, let function = domain.children.first, function.resultType == resultType,
              member.operation == .setLiteral, member.children.count == 1,
              let key = member.children.first, key.resultType == keyType else { return nil }
        func readsEntry(_ node: Self) -> Bool {
            node.operation == .functionApply && node.children.count == 2 && node.resultType == valueType
                && node.children[0].repeats(function) && node.children[1].operation == .boundValue(entry)
        }
        switch children[0].operation {
        case .setDifference:
            return readsEntry(body) ? DictionaryKeyChange(function: function, key: key, value: nil) : nil
        case .union:
            guard body.operation == .ifThenElse, body.children.count == 3, readsEntry(body.children[2]),
                  body.children[0].operation == .equal, body.children[0].children.count == 2,
                  body.children[0].children[0].operation == .boundValue(entry),
                  body.children[0].children[1].repeats(key),
                  body.children[1].resultType == valueType, !body.children[1].reads(entry) else { return nil }
            return DictionaryKeyChange(function: function, key: key, value: body.children[1])
        default: return nil
        }
    }

    /// Whether `other` is the same computation, so that evaluating it once gives the value of both.
    /// The lowerer copies an operand each time the lowered form repeats it; each copy of a function
    /// literal binds its own entry.
    private func repeats(_ other: Self, renaming: [BinderID: BinderID] = [:]) -> Bool {
        guard resultType == other.resultType, children.count == other.children.count else { return false }
        var renaming = renaming
        switch (operation, other.operation) {
        // Each evaluation of these has its own outcome or output.
        case (.randomElement, _), (.randomSubset, _), (.printT, _), (.printReturning, _): return false
        case (.boundValue(let mine), .boundValue(let theirs)):
            return (renaming[mine] ?? mine) == theirs
        case (.functionLiteral(let mine), .functionLiteral(let theirs)): renaming[mine] = theirs
        default: guard operation == other.operation else { return false }
        }
        return zip(children, other.children).allSatisfy { $0.repeats($1, renaming: renaming) }
    }

    private func reads(_ binder: BinderID) -> Bool {
        operation == .boundValue(binder) || children.contains { $0.reads(binder) }
    }
}
