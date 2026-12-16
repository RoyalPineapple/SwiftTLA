/// The compiled location associated with a generated process occurrence.
@_documentation(visibility: internal)
public protocol _NativeProcessLocation {
    associatedtype Location: Hashable & Sendable
    static var location: Location { get }
}

/// The identity of one live process-machine version. It is not part of a formal snapshot.
@_documentation(visibility: internal)
public final class _NativeProcessFreshness: Sendable {
    public init() {}
}

@_documentation(visibility: internal)
public func _nativeProcessFreshnessMatches(_ lhs: _NativeProcessFreshness, _ rhs: _NativeProcessFreshness) -> Bool {
    lhs === rhs
}

/// The complete result of running a pair and its deliveries on a working copy.
@_documentation(visibility: internal)
public struct _NativePreparedPair<Machine, Result>: ~Copyable {
    private let next: Machine
    private let result: Result

    fileprivate init(next: Machine, result: Result) {
        self.next = next
        self.result = result
    }

    public consuming func commit(to machine: inout Machine) -> Result {
        machine = next
        return result
    }
}

@_documentation(visibility: internal)
public func _nativePreparePair<Machine, Result>(
    _ machine: Machine, _ prepare: (inout Machine) throws -> Result
) rethrows -> _NativePreparedPair<Machine, Result> {
    var next = machine
    let result = try prepare(&next)
    return .init(next: next, result: result)
}
