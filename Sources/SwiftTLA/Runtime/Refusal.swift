/// A step said no: a `#when` found its condition false, or a `#oneOf` had no value to choose.
///
/// Every model's steps say no with this one type, written `throws(Refusal)`. A throw of it builds nothing while the
/// program runs: `reason` is text the macro wrote into the program, the check as the author wrote it. The step's
/// writes went to a copy, so the state is unchanged.
public struct Refusal: Error, Sendable, Equatable, CustomStringConvertible {
    /// Why the step said no: the check that failed, such as `count < 2 does not hold`.
    public let reason: StaticString

    @inlinable
    public init(reason: StaticString) { self.reason = reason }

    public var description: String { "\(reason)" }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.description == rhs.description }
}
