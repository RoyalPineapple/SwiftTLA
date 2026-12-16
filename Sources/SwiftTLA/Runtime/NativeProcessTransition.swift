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

/// Checks that a prepared transition still applies at its authored source.
@_documentation(visibility: internal)
@inlinable
public func _nativeValidateProcessEntry<Snapshot: Equatable, Source: _NativeProcessLocation>(
    entry: Snapshot, live: Snapshot, freshness: _NativeProcessFreshness, liveFreshness: _NativeProcessFreshness,
    location: Source.Location, source _: Source.Type
) throws {
    // A machine can leave this location and return to an equal snapshot. The old preparation must still be refused.
    // [Counterexample](../../../Documentation/CompilerSafeguards.md#the-transition-is-typed-the-freshness-check-is-redundant)
    guard freshness === liveFreshness, _nativeEqual(entry, live), _nativeEqual(location, Source.location) else {
        throw GeneratedMachineError.noMatchingSuccessor
    }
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
    // If the second participant refuses, the first must still be unchanged. Keep both updates on the working copy.
    // [Counterexample](../../../Documentation/CompilerSafeguards.md#we-can-publish-the-first-participant-while-we-prepare-the-second)
    let result = try prepare(&next)
    return .init(next: next, result: result)
}
