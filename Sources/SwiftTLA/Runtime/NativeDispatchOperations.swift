@_documentation(visibility: internal)
@inlinable public func _nativeClearBuffer<Element>(_ buffer: inout [Element]) {
    buffer.removeAll(keepingCapacity: true)
}

@_documentation(visibility: internal)
@inlinable public func _nativeCandidateSet<Candidate: Hashable>(_: Candidate.Type) -> _NativeMachineOperations.CandidateSet<Candidate> {
    _NativeMachineOperations.CandidateSet()
}

@_documentation(visibility: internal)
@inlinable public func _nativeInsertCandidate<Candidate: Hashable>(
    _ candidates: inout _NativeMachineOperations.CandidateSet<Candidate>, _ candidate: Candidate
) -> Bool {
    candidates.insert(candidate)
}

@_documentation(visibility: internal)
public func _nativeVisitCandidates<Choice: Sendable, Update: Sendable>(
    _ choices: [Choice], emit: (Update) throws -> Void, candidate: (Choice) throws -> Update?
) throws -> [NativeMachineEvaluationError] {
    try _NativeMachineOperations.visitCandidates(choices, emit: emit, candidate: candidate)
}

@_documentation(visibility: internal)
@inlinable public func _nativeMergeUpdate<Value: Equatable & Sendable>(
    _ current: inout Value?, _ incoming: Value?, equivalent: @Sendable (Value, Value) -> Bool = { $0 == $1 }
) -> Bool {
    _NativeMachineOperations.mergeUpdate(&current, incoming, equivalent: equivalent)
}

@_documentation(visibility: internal)
public func _nativeCollectSendOutcome<Snapshot: Sendable>(
    _ visit: ((Snapshot) -> Void) throws -> [NativeMachineEvaluationError]
) throws -> _NativeSendOutcome<Snapshot> {
    try _NativeSendOutcome.collect(visit)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSendIsEnabled<Snapshot: Sendable>(_ outcome: _NativeSendOutcome<Snapshot>) -> Bool {
    outcome.isEnabled
}

@_documentation(visibility: internal)
@inlinable public func _nativeSelectedSendOutcome<Snapshot: Sendable>(
    _ outcome: _NativeSendOutcome<Snapshot>, missing: GeneratedMachineError, ambiguous: GeneratedMachineError
) throws -> Snapshot {
    try outcome.selected(missing: missing, ambiguous: ambiguous)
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

@_documentation(visibility: internal)
@inlinable public func _nativeBranchYieldBuffer<Registers: Sendable>(_ context: CheckingContext<Registers>?) -> [NativeBranchYield]? {
    context?._recordsBranchYields == true ? [] : nil
}

@_documentation(visibility: internal)
@inlinable public func _nativeAppendBranchYield(_ yields: inout [NativeBranchYield]?, arm: Int?, retained: Bool) {
    yields?.append(.init(arm: arm, retained: retained))
}

@_documentation(visibility: internal)
@inlinable public func _nativePublishBranchYields<Registers: Sendable>(
    _ context: inout CheckingContext<Registers>?, _ yields: [NativeBranchYield]?
) {
    if let yields { context?._appendBranchYields(yields) }
}

@_documentation(visibility: internal)
@inlinable public func _nativePublishSingleBranchYield<Registers: Sendable>(
    _ context: inout CheckingContext<Registers>?, arm: Int?
) {
    if context?._recordsBranchYields == true {
        context?._appendBranchYields([.init(arm: arm, retained: true)])
    }
}

@_documentation(visibility: internal)
@inlinable public func _nativeAppendContents<Element>(_ buffer: inout [Element], _ elements: [Element]) {
    buffer.append(contentsOf: elements)
}
