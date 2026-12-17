import SwiftTLA

extension CompiledEnums {
    /// Whether the variant `name` refers to itself through its payloads, directly or through other variants.
    package func isRecursiveVariant(_ name: String) -> Bool {
        var visited: Set<String> = []
        var pending = variants[name]?.cases.flatMap(\.payload) ?? []
        while let type = pending.popLast() {
            if case .named(let reference) = type {
                if reference == name { return true }
                guard visited.insert(reference).inserted, let variant = variants[reference] else { continue }
                pending.append(contentsOf: variant.cases.flatMap(\.payload))
            }
            pending.append(contentsOf: type.components)
        }
        return false
    }
}

/// One arm of a compiled `switch` over a variant: the case, its payload labels (nil for an unlabelled tuple) and the
/// binder of each payload value the pattern binds.
package struct CompiledVariantArm: Hashable, Sendable {
    package let caseName: String
    package let labels: [String]?
    package let binders: [BinderID?]
    /// The string the subject's tag field holds in this case, and that field's name.
    package let tag: String
    package let tagField: String

    package init(caseName: String, labels: [String]?, binders: [BinderID?], tag: String, tagField: String) {
        self.caseName = caseName
        self.tag = tag
        self.tagField = tagField
        self.labels = labels
        self.binders = binders
    }

    /// The record field that holds payload value `index` of this arm's case, and its position in that field's tuple
    /// (nil for a labelled field).
    package func payloadField(_ index: Int) -> (field: String, position: Int?) {
        if let labels { return (labels[index], nil) }
        return (CompiledVariantCase.valuesField, index + 1)
    }
}

extension IRExpr {
    /// The `switch` as a `CASE` on the subject's tag whose values bind each named payload value with a `LET`: the
    /// meaning TLA+ gives it, written with the evaluator's own operations.
    package func variantSwitchAsCase() -> IRExpr? {
        guard case .variantSwitch(let arms) = operation, let first = arms.first,
              children.count == arms.count + 1 else { return nil }
        let subject = children[0]
        func branch(_ arm: CompiledVariantArm, body: IRExpr) -> CompiledCaseBranch {
            let tag = IRExpr(operation: .recordAccess(arm.tagField), children: [subject])
            let condition = IRExpr(operation: .equal, children: [tag, .value(.string(arm.tag))])
            var value = body
            for (index, binder) in arm.binders.enumerated().reversed() {
                guard let binder else { continue }
                let payload = arm.payloadField(index)
                var read = IRExpr(operation: .recordAccess(payload.field), children: [subject])
                if let position = payload.position { read = .init(operation: .tupleAccess(position), children: [read]) }
                value = .init(operation: .letValue(binder), children: [read, value])
            }
            return .init(condition: condition, value: value)
        }
        let remaining = zip(arms.dropFirst(), children.dropFirst(2)).map { arm, body in branch(arm, body: body) }
        return .caseExpr(branch(first, body: children[1]), remaining, otherwise: nil)
    }
}
