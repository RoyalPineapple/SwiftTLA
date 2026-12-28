/// Strict send distinguishes the first result from any different result.
/// Continue after ambiguity so a later evaluation fault still surfaces.
@_documentation(visibility: internal)
public func _nativeCollectSendOutcome<Snapshot: Sendable & Equatable>(
    _ produce: ((Snapshot, TransitionEffectObservation?) -> Void) throws -> Void
) throws -> _NativeSendOutcome<Snapshot> {
    var first: (snapshot: Snapshot, reply: TransitionEffectObservation?)?
    var successes = 0
    // A throwing producer stops here, including after ambiguity. Only a
    // completed traversal can publish its multiplicity.
    try produce { snapshot, reply in
        if let first {
            guard successes < 2, first.snapshot != snapshot || first.reply != reply else { return }
        } else {
            first = (snapshot, reply)
        }
        successes = OutcomeDispatch.recordSuccess(successes)
    }
    switch OutcomeDispatch.classify(successes: successes) {
    case .missing: return .none
    case .one:
        guard let first else { preconditionFailure("A single result requires a first snapshot.") }
        return .one(first.snapshot)
    case .ambiguous: return .many
    }
}

@_documentation(visibility: internal)
@inlinable public func _nativeSendIsEnabled<Snapshot: Sendable>(_ outcome: _NativeSendOutcome<Snapshot>) -> Bool {
    outcome.isEnabled
}

@_documentation(visibility: internal)
@inlinable public func _nativeSelectedSendOutcome<Snapshot: Sendable>(
    _ outcome: @autoclosure () throws -> _NativeSendOutcome<Snapshot>
) throws -> Snapshot {
    let (found, reason) = try RefusalReasons.collecting(outcome)
    return try found.selected(reason: reason)
}

@_documentation(visibility: internal)
@inlinable public func _nativeIsModelEvaluationFailure(_ failure: NativeMachineEvaluationError) -> Bool {
    failure.isModelEvaluationFailure
}

@_documentation(visibility: internal)
public func _nativeInitialCandidates<Value: Sendable>(
    selecting selected: Value?, enumerate: () throws -> [Value], contains: (Value) throws -> Bool
) throws -> [Value] {
    try _NativeMachineOperations.initialCandidates(selecting: selected, enumerate: enumerate, contains: contains)
}
