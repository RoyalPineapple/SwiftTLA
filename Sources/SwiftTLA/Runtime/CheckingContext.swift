#if canImport(os)
import os
#else
import Synchronization
#endif

/// A reached checked addition that stopped an ordered assignment.
public struct NativeOrderedIntAssignmentFailure: Equatable, Sendable {
    /// Zero-based ordinal of the generated action.
    public let actionOrdinal: Int
    /// One-based ordinal of the assignment within the action.
    public let assignmentOrdinal: Int
    /// Values of earlier assignments in evaluation order, including repeated targets.
    public let preceding: [Int]
    public let reason: NativeMachineEvaluationError
}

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
    case addition(NativeOrderedIntAssignmentFailure)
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

    public var registers: Registers {
        _read {
            observations?.recordRegisterRead()
            yield storedRegisters
        }
        _modify {
            observations?.recordRegisterWrite(mayRead: true)
            defer { arrivalRegisters?.record(storedRegisters) }
            yield &storedRegisters
        }
    }

    /// A concrete stored field can be assigned without reading any previous register value.
    @_documentation(visibility: internal)
    public mutating func _assignCheckingRegister<Value>(_ value: Value, at field: WritableKeyPath<Registers, Value>) {
        observations?.recordRegisterWrite(mayRead: MemoryLayout<Registers>.offset(of: field) == nil)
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
    private var recordsArrivalEvaluationFailure = false
    fileprivate private(set) var recordsAlternativeFailures = false

    /// Reached addition failures retained during checked execution, if enabled.
    public var orderedIntAssignmentFailures: [NativeOrderedIntAssignmentFailure]? {
        guard !recordsAlternativeFailures else { return nil }
        return assignmentFailures?.compactMap {
            guard case .addition(let failure) = $0 else { return nil }
            return failure
        }
    }

    fileprivate var recordsOrderedIntAssignmentFailures: Bool {
        !recordsAlternativeFailures && assignmentFailures != nil
    }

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

    public mutating func startRecordingOrderedIntAssignmentFailures() {
        recordsAlternativeFailures = false
        assignmentFailures = []
    }

    package mutating func startRecordingActionFailureHistory() {
        recordsAlternativeFailures = true
        assignmentFailures = []
    }

    package mutating func finishRecordingActionFailureHistory() -> [NativeAlternativeFailure] {
        guard recordsAlternativeFailures else { return [] }
        defer {
            assignmentFailures = nil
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

    fileprivate mutating func record(_ observation: AssignmentFailureObservation) {
        assignmentFailures?.append(observation)
    }

    package mutating func advanceLevel() throws {
        let (next, overflow) = currentLevel.addingReportingOverflow(1)
        guard !overflow else { throw ExplorationError.levelOverflow }
        currentLevel = next
    }
}

@_documentation(visibility: internal)
public func _recordNativeOrderedIntAssignmentFailure<Registers>(
    _ context: inout CheckingContext<Registers>?, actionOrdinal: Int, assignmentOrdinal: Int,
    preceding: @autoclosure () -> [Int], reason: NativeMachineEvaluationError
) {
    guard context?.recordsOrderedIntAssignmentFailures == true,
          case .integerOverflow(.addition, _) = reason else { return }
    context?.record(.addition(.init(actionOrdinal: actionOrdinal, assignmentOrdinal: assignmentOrdinal,
                                    preceding: preceding(), reason: reason)))
}

@_documentation(visibility: internal)
public func _recordNativeAlternativeFailure<Registers>(
    _ context: inout CheckingContext<Registers>?, action: Int, branch: Int, site: Int, target: Int,
    before: @autoclosure () -> [(binding: Int, target: Int, value: TLAValue)], reason: NativeMachineEvaluationError
) {
    guard context?.recordsAlternativeFailures == true else { return }
    let bindings = before().map { NativeAlternativeFailure.Binding(binding: $0.binding, target: $0.target, value: $0.value) }
    context?.record(.alternative(.init(action: action, location: .arm(branch), site: site, target: target,
                                       before: bindings, reason: reason)))
}

@_documentation(visibility: internal)
public func _recordNativeSharedPrefixFailure<Registers>(
    _ context: inout CheckingContext<Registers>?, action: Int, site: Int, target: Int,
    before: @autoclosure () -> [(binding: Int, target: Int, value: TLAValue)], reason: NativeMachineEvaluationError
) {
    guard context?.recordsAlternativeFailures == true else { return }
    let bindings = before().map { NativeAlternativeFailure.Binding(binding: $0.binding, target: $0.target, value: $0.value) }
    context?.record(.alternative(.init(action: action, location: .sharedPrefix, site: site, target: target,
                                       before: bindings, reason: reason)))
}
