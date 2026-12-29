/// A disabled step carries its authored guard or empty choice reason.
/// A modeled business denial is a normal reply from an enabled step.
public struct Refusal: Error, Sendable, Equatable, CustomStringConvertible {
    /// Why the step said no: the check that failed, such as `count < 2 does not hold`.
    public let reason: StaticString

    @usableFromInline let mailboxFull: Bool

    @inlinable
    public init(reason: StaticString) {
        self.reason = reason
        mailboxFull = false
    }

    init(fullMailbox reason: StaticString) {
        self.reason = reason
        mailboxFull = true
    }

    public var description: String { "\(reason)" }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.description == rhs.description }
}

/// Generated dispatch also accepts existing actions written with plain `throws`.
/// Preserve their refusal verbatim. An unexpected error stops the in-place step.
@_documentation(visibility: internal)
@inlinable
public func _refusing<Result>(_ body: () throws -> Result) throws(Refusal) -> Result {
    do {
        return try body()
    } catch let refusal as Refusal {
        throw refusal
    } catch {
        _failInPlaceStep(error)
    }
}
