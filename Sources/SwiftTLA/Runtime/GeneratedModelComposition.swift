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

/// Rebuild a refinement field in the receiving model's types: the value with the same formal value. The
/// refinement check runs the author's getter, so this runs on each mapped state. A value the receiving type
/// cannot hold (a case it lacks, a string that is not a step label) is a fault in the mapping.
public func formalProjection<Source, Target>(_ value: Source) -> Target {
    guard let source = value as? any TLAValueConvertible, let type = Target.self as? any TLAValueType.Type,
          let target = type.init(formalValue: source.tlaValue) as? Target else {
        preconditionFailure("formalProjection(_:) cannot write a \(Source.self) as a \(Target.self).")
    }
    return target
}
