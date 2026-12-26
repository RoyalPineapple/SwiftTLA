#if canImport(os)
import os
#else
import Synchronization
#endif

package struct NativeAlternativeFailure: Equatable, Sendable {
    package struct Binding: Equatable, Sendable {
        package let binding: Int
        package let target: Int
        package let value: TLAValue
    }

    package enum Location: Equatable, Sendable {
        case sharedPrefix
        case arm(Int)
    }

    package let action: Int
    package let location: Location
    package let site: Int
    package let target: Int
    package let before: [Binding]
    package let reason: NativeMachineEvaluationError
}

private enum AssignmentFailureObservation: Sendable {
    case alternative(NativeAlternativeFailure)
}

/// Access to the run-owned context observed during checked successor generation or action constraints.
public struct NativeCheckingContextAccess: Equatable, Sendable {
    public internal(set) var readsRegisters = false
    public internal(set) var writesRegisters = false
    /// A handwritten machine borrowed the registers for mutation. The borrow can also read prior values.
    public internal(set) var registerMutationMayRead = false
    /// Depth read through CheckingContext. Invariants and VIEW receive a discovery level separately.
    public internal(set) var readsLevel = false

    package var mayDependOnTraversal: Bool { readsRegisters || readsLevel || registerMutationMayRead }
    package var accessed: Bool { readsRegisters || readsLevel || writesRegisters }
}

package final class CheckingContextObservations: Sendable {
    private struct Observations: Sendable {
        var access = NativeCheckingContextAccess()
        var queueCapacityRejections = 0
    }

    #if canImport(os)
    private let state = OSAllocatedUnfairLock(initialState: Observations())
    #else
    private let state = Mutex(Observations())
    #endif

    package func recordRegisterRead() { state.withLock { $0.access.readsRegisters = true } }

    package func recordRegisterWrite(mayRead: Bool) {
        state.withLock {
            $0.access.writesRegisters = true
            if mayRead { $0.access.registerMutationMayRead = true }
        }
    }

    package func recordLevelRead() { state.withLock { $0.access.readsLevel = true } }
    package func recordQueueCapacityRejection() { state.withLock { $0.queueCapacityRejections += 1 } }

    package var observed: NativeCheckingContextAccess { state.withLock { $0.access } }
    package var queueCapacityRejections: Int { state.withLock { $0.queueCapacityRejections } }
}

/// The latest register value while the generated visitor has an exclusive borrow of its context.
package final class ArrivalCheckingRegisters<Registers: Sendable>: Sendable {
    #if canImport(os)
    private let storage: OSAllocatedUnfairLock<Registers>
    #else
    private let storage: Mutex<Registers>
    #endif

    package init(_ registers: Registers) {
        #if canImport(os)
        storage = OSAllocatedUnfairLock(initialState: registers)
        #else
        storage = Mutex(registers)
        #endif
    }

    package var current: Registers { storage.withLock { $0 } }
    package func record(_ registers: Registers) { storage.withLock { $0 = registers } }
}

/// Run-owned data that does not participate in model-state identity.
public struct CheckingContext<Registers: Sendable>: Sendable {
    /// The generated action visitor supplies the actual result before visiting its successor.
    @_documentation(visibility: internal)
    public internal(set) var _linkedReplyRecorder: (@Sendable (TransitionEffectObservation?) -> Void)?

    var linkedStepRecorder: (@Sendable (Int?, [TransitionEffectObservation]) -> Void)?

    private var branchYieldBatches: [[NativeBranchYield]]?

    public mutating func startRecordingBranchYields() { branchYieldBatches = [] }

    public mutating func finishRecordingBranchYields() -> [NativeBranchYield] {
        finishRecordingBranchYieldBatches().flatMap { $0 }
    }

    package mutating func finishRecordingBranchYieldBatches() -> [[NativeBranchYield]] {
        defer { branchYieldBatches = nil }
        return branchYieldBatches ?? []
    }

    @_documentation(visibility: internal)
    public var _recordsBranchYields: Bool { branchYieldBatches != nil }

    @_documentation(visibility: internal)
    public mutating func _appendBranchYields(_ yields: [NativeBranchYield]) {
        if !yields.isEmpty { branchYieldBatches?.append(yields) }
    }

    private var storedRegisters: Registers
    private let observations: CheckingContextObservations?
    private let arrivalRegisters: ArrivalCheckingRegisters<Registers>?

    // Generation holds an exclusive borrow of its context during a visitor callback. The constraint
    // receives a separate borrow while both see the same run-owned checking registers.
    var sharesRegisters = false

    public var registers: Registers {
        _read {
            observations?.recordRegisterRead()
            if sharesRegisters, let arrivalRegisters {
                yield arrivalRegisters.current
            } else {
                yield storedRegisters
            }
        }
        _modify {
            observations?.recordRegisterWrite(mayRead: true)
            if sharesRegisters, let arrivalRegisters { storedRegisters = arrivalRegisters.current }
            defer { arrivalRegisters?.record(storedRegisters) }
            yield &storedRegisters
        }
    }

    /// A concrete stored field can be assigned without reading any previous register value.
    @_documentation(visibility: internal)
    public mutating func _assignCheckingRegister<Value>(_ value: Value, at field: WritableKeyPath<Registers, Value>) {
        observations?.recordRegisterWrite(mayRead: MemoryLayout<Registers>.offset(of: field) == nil)
        if sharesRegisters, let arrivalRegisters { storedRegisters = arrivalRegisters.current }
        storedRegisters[keyPath: field] = value
        arrivalRegisters?.record(storedRegisters)
    }

    @_documentation(visibility: internal)
    public func _recordQueueCapacityRejection() { observations?.recordQueueCapacityRejection() }

    private(set) var currentLevel: Int = 0

    public var level: Int {
        observations?.recordLevelRead()
        return currentLevel
    }
    private var assignmentFailures: [AssignmentFailureObservation]?
    // A nil entry preserves the occurrence count when a formal value cannot be projected.
    fileprivate var reachedWrites: [NativeAlternativeFailure.Binding?]?
    private var recordsArrivalEvaluationFailure = false
    fileprivate private(set) var recordsAlternativeFailures = false

    public init(registers: Registers) {
        self.init(registers: registers, observations: nil)
    }

    package init(registers: Registers, observations: CheckingContextObservations?,
         arrivalRegisters: ArrivalCheckingRegisters<Registers>? = nil, level: Int = 0) {
        storedRegisters = registers
        self.observations = observations
        self.arrivalRegisters = arrivalRegisters
        currentLevel = level
    }

    package mutating func startRecordingActionFailureHistory() {
        recordsAlternativeFailures = true
        assignmentFailures = []
        reachedWrites = []
    }

    package mutating func finishRecordingActionFailureHistory() -> [NativeAlternativeFailure] {
        guard recordsAlternativeFailures else { return [] }
        defer {
            assignmentFailures = nil
            reachedWrites = nil
            recordsAlternativeFailures = false
        }
        return assignmentFailures?.compactMap {
            guard case .alternative(let failure) = $0 else { return nil }
            return failure
        } ?? []
    }

    package mutating func startRecordingArrivalEvaluationFailure() {
        recordsArrivalEvaluationFailure = true
    }

    @_documentation(visibility: internal)
    public mutating func _prepareArrivalEvaluationAction() {
        if recordsArrivalEvaluationFailure { startRecordingActionFailureHistory() }
    }

    @_documentation(visibility: internal)
    public mutating func _arrivalEvaluationFailure<Action: Hashable & Sendable>(
        action: Action, failures: [NativeMachineEvaluationError]
    ) -> MachineActionEvaluationFailure<Action>? {
        guard recordsArrivalEvaluationFailure, let first = failures.first else { return nil }
        let history = finishRecordingActionFailureHistory()
        let detail = failures.elementsEqual(history.lazy.map(\.reason)) ? history.first : nil
        return .init(action: action, reason: first, orderedFailure: detail)
    }

    package mutating func advanceLevel() throws {
        let (next, overflow) = currentLevel.addingReportingOverflow(1)
        guard !overflow else { throw ExplorationError.levelOverflow }
        currentLevel = next
    }
}

/// A nested enabledness query inspects a transition without taking it.
@_documentation(visibility: internal)
public func _nativeWithoutWriteHistory<Registers, Result>(
    _ context: inout CheckingContext<Registers>?, _ evaluate: (inout CheckingContext<Registers>?) throws -> Result
) rethrows -> Result {
    guard let prefix = context?.reachedWrites else { return try evaluate(&context) }
    context?.reachedWrites = nil
    defer { context?.reachedWrites = prefix }
    return try evaluate(&context)
}
