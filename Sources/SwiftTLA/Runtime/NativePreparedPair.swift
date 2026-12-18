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
    // [Compiler invariants](../../SwiftTLACompiler/README.md#atomic-publication)
    let result = try prepare(&next)
    return .init(next: next, result: result)
}
