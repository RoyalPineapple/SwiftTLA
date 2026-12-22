/// One argument of the abstract model's initializer in a refinement.
package struct GeneratedModelFieldBinding: Hashable, Sendable {
    package let fieldName: String
    package let source: StateExpr
    package let projected: Bool
    /// The enum type of a value the parser typed, which a formal literal alone does not carry
    /// (`Node.other` encodes to the model value `other`).
    package let valueType: CompiledValueType?

    package init(fieldName: String, source: StateExpr, projected: Bool = false, valueType: CompiledValueType? = nil) {
        self.fieldName = fieldName
        self.source = source
        self.projected = projected
        self.valueType = valueType
    }
}

/// A refinement of another model through its full Swift initializer. The target owns the split
/// between settings and state.
package struct GeneratedModelRefinement: Sendable {
    package let name: String
    package let reference: PropertyReference
    /// The authored type of the abstract model.
    package let target: String
    package let behavior: ModelBehavior
    package let fieldMappings: [GeneratedModelFieldBinding]

    package init(name: String, reference: PropertyReference, target: String, behavior: ModelBehavior,
        fieldMappings: [GeneratedModelFieldBinding]) {
        self.name = name
        self.reference = reference
        self.target = target
        self.behavior = behavior
        self.fieldMappings = fieldMappings
    }
}

/// Rebuild a refinement field in the receiving model's nominal types. The compiler
/// checks the conversion against the destination while emitting the mapping.
public func formalProjection<Source, Target>(_ value: Source) -> Target { // swiftlint:disable:this unavailable_function
    preconditionFailure("formalProjection(_:) is only meaningful in a model refinement.")
}
