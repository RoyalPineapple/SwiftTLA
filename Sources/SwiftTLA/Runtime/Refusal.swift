/// A disabled step carries its authored guard or empty choice reason.
/// A modeled business denial is a normal reply from an enabled step.
public struct Refusal: Error, Sendable, Equatable, CustomStringConvertible {
    /// Why the step said no: the check that failed, such as `count < 2 does not hold`.
    public let reason: StaticString

    /// A mailbox refusal carries the actual failed reservation. Ordinary
    /// receiver guards may use the same text without reporting backpressure.
    @usableFromInline let rejectedDemand: Int?

    @inlinable
    public init(reason: StaticString) {
        self.reason = reason
        rejectedDemand = nil
    }

    init(fullMailbox reason: StaticString, demand: Int) {
        self.reason = reason
        rejectedDemand = demand
    }

    package static func outboxFull(_ events: Int) -> Self {
        .init(fullMailbox: "outbox full", demand: events)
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
