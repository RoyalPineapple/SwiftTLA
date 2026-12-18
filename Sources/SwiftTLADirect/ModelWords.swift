/// The action is not enabled in this state. The run stops and the state does not change.
public struct Refused: Error, Equatable, Sendable {
    @inlinable
    public init() {}
}

/// Enables the action only when `condition` holds.
///
/// A false condition stops the action. Its writes go to a copy of the state, so none of them lands.
@inlinable
@inline(__always)
public func require(_ condition: Bool) throws {
    if !condition { throw Refused() }
}

/// Chooses any element of `values`. A check runs the action once for each element.
///
/// A check tries every element, so the order of `values` does not change its result.
@inlinable
public func oneOf<Values: RandomAccessCollection>(_ values: Values) throws -> Values.Element {
    guard let script = ChoiceScript.current else {
        preconditionFailure("oneOf(_:) is only meaningful while a check or a machine runs the action.")
    }
    let index = try script.choose(among: values.count)
    return values[values.index(values.startIndex, offsetBy: index)]
}

/// Chooses any element of `values`, which have no order of their own: a `Set`, or the keys of a `Dictionary`.
///
/// A check tries every element. Equal sets can list their members in different orders, so the step keeps one order
/// for all its runs.
@inlinable
public func oneOf<Values: Collection>(_ values: Values) throws -> Values.Element {
    guard let script = ChoiceScript.current else {
        preconditionFailure("oneOf(_:) is only meaningful while a check or a machine runs the action.")
    }
    return try script.choose(from: values)
}
