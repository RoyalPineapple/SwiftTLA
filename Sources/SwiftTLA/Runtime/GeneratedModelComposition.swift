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
