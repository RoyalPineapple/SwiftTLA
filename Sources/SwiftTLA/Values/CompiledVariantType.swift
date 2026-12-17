/// One case of an authored enum whose cases carry payloads, such as `case node(Tree, Int, Tree)`.
///
/// Its TLA+ value is a record tagged with the case name: `[tag |-> "node", values |-> <<l, k, r>>]` when the payload
/// is unlabelled, `[tag |-> "node", left |-> l, key |-> k, right |-> r]` when every value has a label, and
/// `[tag |-> "leaf"]` when the case has no payload. `@TLAName("Leaf")` on the case changes its tag, and
/// `@TLATag("type")` on the enum changes the field that holds it, as in `[type |-> "phase1a", bal |-> 1]`.
package struct CompiledVariantCase: Hashable, Sendable {
    package let name: String
    /// The label of each payload value, when the case labels every value; nil when it labels none.
    package let labels: [String]?
    package let payload: [CompiledValueType]
    /// The string the tag field holds for this case: the case name, or its `@TLAName`.
    package let tag: String
    /// The field of the case's record that holds `tag`: `tag`, or the enum's `@TLATag`.
    package let tagField: String

    package init(name: String, labels: [String]?, payload: [CompiledValueType],
                 tag: String? = nil, tagField: String = CompiledVariantCase.defaultTagField) {
        self.name = name
        self.labels = labels
        self.payload = payload
        self.tag = tag ?? name
        self.tagField = tagField
    }

    /// The field that holds the case's tag when the enum names none.
    package static let defaultTagField = "tag"
    /// The field of an unlabelled case's record that holds the payload, a tuple.
    package static let valuesField = "values"

    /// The fields of the case's record, in order: the tag, then the labelled values or the one tuple of values.
    package var recordFields: [CompiledFieldType] {
        let tag = CompiledFieldType(name: tagField, type: .string)
        if payload.isEmpty { return [tag] }
        guard let labels else { return [tag, .init(name: Self.valuesField, type: .tuple(payload))] }
        return [tag] + zip(labels, payload).map { CompiledFieldType(name: $0, type: $1) }
    }

    package var recordFieldNames: [String] { recordFields.map(\.name) }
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

    /// The case whose record holds `tag` in its tag field.
    package func variantCase(tagged tag: String) -> CompiledVariantCase? {
        cases.first { $0.tag == tag }
    }

    /// The field of every case's record that holds the case's tag.
    package var tagField: String { cases.first?.tagField ?? CompiledVariantCase.defaultTagField }
}
