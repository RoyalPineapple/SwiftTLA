/// One case of an authored enum whose cases carry payloads, such as `case node(Tree, Int, Tree)`.
///
/// Its TLA+ value is a record tagged with the case name: `[tag |-> "node", values |-> <<l, k, r>>]` when the payload
/// is unlabelled, `[tag |-> "node", left |-> l, key |-> k, right |-> r]` when every value has a label, and
/// `[tag |-> "leaf"]` when the case has no payload.
package struct CompiledVariantCase: Hashable, Sendable {
    package let name: String
    /// The label of each payload value, when the case labels every value; nil when it labels none.
    package let labels: [String]?
    package let payload: [CompiledValueType]

    package init(name: String, labels: [String]?, payload: [CompiledValueType]) {
        self.name = name
        self.labels = labels
        self.payload = payload
    }

    /// The field of every case's record that holds the case name.
    package static let tagField = "tag"
    /// The field of an unlabelled case's record that holds the payload, a tuple.
    package static let valuesField = "values"

    /// The fields of the case's record, in order: the tag, then the labels or the one tuple of values.
    package var recordFieldNames: [String] {
        if payload.isEmpty { return [Self.tagField] }
        return [Self.tagField] + (labels ?? [Self.valuesField])
    }
}

/// An authored enum whose cases carry payloads: a sum of tagged records. Its payloads may name the enum itself,
/// directly or through a collection or another such enum, which makes it recursive (`indirect enum Tree`).
///
/// A value type names it as `.named(name)`, resolved through `CompiledEnums.variants`, so a recursive type is a
/// finite tree of types with a back-reference by name.
package struct CompiledVariantType: Hashable, Sendable {
    package let name: String
    package let cases: [CompiledVariantCase]

    package init(name: String, cases: [CompiledVariantCase]) {
        self.name = name
        self.cases = cases
    }

    package func variantCase(named caseName: String) -> CompiledVariantCase? {
        cases.first { $0.name == caseName }
    }
}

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

    package init(caseName: String, labels: [String]?, binders: [BinderID?]) {
        self.caseName = caseName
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

extension CompiledExpression {
    /// The `switch` as a `CASE` on the subject's tag whose values bind each named payload value with a `LET`: the
    /// meaning TLA+ gives it, written with the evaluator's own operations.
    package func variantSwitchAsCase() -> CompiledExpression? {
        guard case .variantSwitch(let arms) = operation, children.count == arms.count + 1 else { return nil }
        let subject = children[0]
        var branches: [CompiledExpression] = []
        for (arm, body) in zip(arms, children.dropFirst()) {
            let tag = CompiledExpression(operation: .recordAccess(CompiledVariantCase.tagField), children: [subject])
            branches.append(.init(operation: .equal, children: [tag, .value(.string(arm.caseName))]))
            var value = body
            for (index, binder) in arm.binders.enumerated().reversed() {
                guard let binder else { continue }
                let payload = arm.payloadField(index)
                var read = CompiledExpression(operation: .recordAccess(payload.field), children: [subject])
                if let position = payload.position { read = .init(operation: .tupleAccess(position), children: [read]) }
                value = .init(operation: .letValue(binder), children: [read, value])
            }
            branches.append(value)
        }
        return .init(operation: .caseExpr(hasOtherwise: false), children: branches)
    }
}
