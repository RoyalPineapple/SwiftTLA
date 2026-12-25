import Foundation

/// Applies one generated refinement mapping. `Target` is the abstract model's field type, which the call takes
/// from the field it is passed to; the generated body builds that type field by field or case by case.
@inlinable
public func _refinementMapping<Source, Target>(_ value: Source, _ convert: (Source) throws -> Target) rethrows -> Target {
    try convert(value)
}

/// Applies one generated refinement mapping to a function: `Target` is the abstract model's dictionary type,
/// taken from the field it is passed to, so each key and value conversion is inferred from its key and value types.
@inlinable
public func _refinementFunction<Source: Sequence, SourceKey, SourceValue, Target: _NativeFunctionStorage>(
    _ function: Source, key: (SourceKey) throws -> Target.Key, value: (SourceValue) throws -> Target.Value
) rethrows -> Target where Source.Element == (key: SourceKey, value: SourceValue) {
    var result = Target()
    for entry in function { result[try key(entry.key)] = try value(entry.value) }
    return result
}

/// A concrete string mapped into the abstract model: the same string, or the abstract enum case whose raw value is
/// that string. Swift picks the overload from the field it is passed to.
@inlinable
public func _refinementString(_ value: String) throws -> String { value }

@inlinable
public func _refinementString<Target: RawRepresentable>(_ value: String) throws -> Target where Target.RawValue == String {
    try _NativeMachineOperations.refinementRawValue(value)
}

/// A concrete integer mapped into the abstract model: the same integer, or the abstract enum case whose raw value
/// it is. Swift picks the overload from the field it is passed to.
@inlinable
public func _refinementInteger(_ value: Int) throws -> Int { value }

@inlinable
public func _refinementInteger<Target: RawRepresentable>(_ value: Int) throws -> Target where Target.RawValue == Int {
    try _NativeMachineOperations.refinementRawValue(value)
}

/// A concrete enum case mapped into the abstract model: the same value when the field has the same type, or the
/// abstract case with the same raw value. A case the abstract enum lacks throws at that value.
@inlinable
public func _refinementCase<Value>(_ value: Value) throws -> Value { value }

@inlinable
public func _refinementCase<Source: RawRepresentable, Target: RawRepresentable>(_ value: Source) throws -> Target
where Source.RawValue == Target.RawValue {
    try _NativeMachineOperations.refinementRawValue(value.rawValue)
}

/// An enum with no raw type: each case is the TLC model value its macro names.
public protocol _ModelValueEnum: CaseIterable, TLAValueType {}

/// A concrete model-value case mapped into the abstract model: the abstract case with the same model value.
@inlinable
public func _refinementCase<Source: _ModelValueEnum, Target: _ModelValueEnum>(_ value: Source) throws -> Target {
    let formal = value.tlaValue
    guard let match = Target.allCases.first(where: { $0.tlaValue == formal }) else {
        throw TLAStateProjectionDiagnostic.invalidValue(path: String(reflecting: Target.self))
    }
    return match
}

/// A failed value operation while executing a generated Swift machine.
public enum NativeMachineEvaluationError: Error, Equatable, Sendable, CustomStringConvertible {
    public enum IntegerOperation: String, Equatable, Sendable {
        case addition
        case subtraction
        case multiplication
        case division
        case remainder
        case negation
        case summation
    }

    public enum CollectionOperation: String, Equatable, Sendable {
        case integerRange
        case functionSet
    }

    case recursionDepthExceeded(Int)
    case noMatchingCase
    case checkingContextRequired
    case noSatisfyingChoice
    case collectionCardinalityOverflow(CollectionOperation, operands: [Int])
    case powerSetTooLarge(actualCount: Int, maximumCount: Int)
    case nonEnumerableSequenceDomain
    case nonEnumerableIntegerDomain
    case nonEnumerableStringDomain
    case nonEnumerableKeyDomain
    case integerOverflow(IntegerOperation, operands: [Int])
    case divisionByZero
    case negativeModuloDivisor(Int)
    case indexOutOfBounds(index: Int, count: Int)
    case invalidSequenceDomain(keys: [Int])
    case emptySequence
    case functionArgumentOutsideDomain
    case tupleIndexOutsideDomain(Int)
    case recordFieldUnavailable(_NativeString)
    case invalidRandomSubsetCount(Int)
    case emptyRandomElementDomain
    /// A model's `assert` that no claim checks was false: where its call is, and its message.
    case assertionFailed(place: String, message: String)

    /// Execution limits and missing context do not establish a model failure.
    @_documentation(visibility: internal)
    public var isModelEvaluationFailure: Bool {
        switch self {
        case .nonEnumerableIntegerDomain, .nonEnumerableStringDomain, .nonEnumerableKeyDomain, .nonEnumerableSequenceDomain,
             .collectionCardinalityOverflow, .powerSetTooLarge,
             .recursionDepthExceeded, .checkingContextRequired:
            false
        case .noMatchingCase, .noSatisfyingChoice, .integerOverflow,
             .divisionByZero, .negativeModuloDivisor, .indexOutOfBounds,
             .invalidSequenceDomain, .emptySequence, .functionArgumentOutsideDomain,
             .tupleIndexOutsideDomain, .recordFieldUnavailable,
             .invalidRandomSubsetCount, .emptyRandomElementDomain, .assertionFailed:
            true
        }
    }

    public var description: String {
        switch self {
        case .integerOverflow(let operation, let operands):
            return "Integer \(operation.rawValue) overflowed for \(operands.map(String.init).joined(separator: ", "))"
        case .recursionDepthExceeded(let limit): return "Recursive operator depth exceeds \(limit)"
        case .noMatchingCase: return "No CASE branch matched"
        case .checkingContextRequired: return "This expression requires a checking run context"
        case .noSatisfyingChoice: return "No value satisfies CHOOSE"
        case .collectionCardinalityOverflow(let operation, let operands):
            return "Collection \(operation.rawValue) cardinality overflowed for \(operands.map(String.init).joined(separator: ", "))"
        case .powerSetTooLarge(let actual, let maximum):
            return "Power set input has \(actual) elements; maximum representable input is \(maximum)"
        case .nonEnumerableSequenceDomain:
            return "Seq over a nonempty set cannot be exhaustively enumerated"
        case .nonEnumerableIntegerDomain:
            return "The mathematical integer domain cannot be exhaustively enumerated"
        case .nonEnumerableStringDomain:
            return "The mathematical string domain cannot be exhaustively enumerated"
        case .nonEnumerableKeyDomain:
            return "Every value of a key type cannot be enumerated: "
                + "check with a `CaseIterable` type for the parameter, or bind the keys in the configuration"
        case .divisionByZero: return "Division by zero"
        case .negativeModuloDivisor(let divisor): return "Modulo requires a positive divisor; received \(divisor)"
        case .indexOutOfBounds(let index, let count): return "Index \(index) out of bounds (1..\(count))"
        case .invalidSequenceDomain(let keys): return "Sequence function requires domain 1...count; received \(keys)"
        case .emptySequence: return "Expected a nonempty sequence"
        case .functionArgumentOutsideDomain: return "Function argument is outside its domain"
        case .tupleIndexOutsideDomain(let index): return "Tuple index \(index) is outside its domain"
        case .recordFieldUnavailable(let field): return "Record field \(field) is unavailable"
        case .invalidRandomSubsetCount(let count): return "RandomSubset requires a nonnegative count; received \(count)"
        case .emptyRandomElementDomain: return "RandomElement requires a nonempty domain"
        case .assertionFailed(let place, let message): return "assert failed at \(place)" + (message.isEmpty ? "" : ": " + message)
        }
    }
}

/// A generated action failed while evaluating a successor, before committing state.
public struct MachineActionEvaluationFailure<Action: Hashable & Sendable>: Error, Equatable, Sendable {
    public let action: Action
    public let reason: NativeMachineEvaluationError
    package let orderedFailure: NativeAlternativeFailure?

    public init(action: Action, reason: NativeMachineEvaluationError) {
        self.init(action: action, reason: reason, orderedFailure: nil)
    }

    package init(action: Action, reason: NativeMachineEvaluationError, orderedFailure: NativeAlternativeFailure?) {
        self.action = action
        self.reason = reason
        self.orderedFailure = orderedFailure
    }

    /// Equality identifies the failed invocation and reason. A checking run may also retain its evaluation history.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.action == rhs.action && lhs.reason == rhs.reason
    }
}

/// A reached initial failure with an immutable prefix for formal projection.
public struct InitialEvaluationFailure: Sendable {
    public enum Site: Equatable, Sendable {
        case initializer(Int)
        case selectedInvariant

        package var initializerOrdinal: Int? {
            if case .initializer(let ordinal) = self { return ordinal }
            return nil
        }
    }

    public let site: Site
    public let failure: NativeMachineEvaluationError
    private let projectBefore: @Sendable () throws -> TLAStateProjection

    public init(site: Site, failure: NativeMachineEvaluationError,
                projectingBefore: @escaping @Sendable () throws -> TLAStateProjection) {
        self.site = site
        self.failure = failure
        self.projectBefore = projectingBefore
    }

    /// Convert the captured prefix only at the formal evidence boundary.
    public func formalBindingsBeforeFailure() throws -> TLAStateProjection {
        try projectBefore()
    }
}

/// Successful alternatives and the model failures encountered while visiting initial branches.
public struct InitialEvaluationOutcomes<State: Sendable>: Sendable {
    public let states: [State]
    public let failures: [InitialEvaluationFailure]

    private var selectedFailure: InitialEvaluationFailure? {
        let index = OutcomeDispatch.firstFailureIndex(count: failures.count)
        return index == 0 ? nil : failures[index - 1]
    }
    public var firstFailure: NativeMachineEvaluationError? { selectedFailure?.failure }
    public var firstFailureInitializerOrdinal: Int? { selectedFailure?.site.initializerOrdinal }

    public init(states: [State], failures: [InitialEvaluationFailure]) {
        self.states = states
        self.failures = failures
    }
}

/// Keep generated outcome construction in library scope, away from caller initializers.
@_documentation(visibility: internal)
public func _nativeInitialOutcomes<State: Sendable>(
    states: [State], failures: [InitialEvaluationFailure]
) -> InitialEvaluationOutcomes<State> {
    InitialEvaluationOutcomes(states: states, failures: failures)
}

/// Keep generated outcome reads and conversion outside caller specializations.
@_documentation(visibility: internal)
public func _mapNativeInitialOutcomes<Source: Sendable, Result: Sendable>(
    _ outcomes: InitialEvaluationOutcomes<Source>, _ transform: (Source) -> Result
) -> InitialEvaluationOutcomes<Result> {
    _nativeInitialOutcomes(states: _mapNativeOutcomes(outcomes.states, transform), failures: outcomes.failures)
}

/// Keep generated first-failure selection and state reads in library scope.
@_documentation(visibility: internal)
public func _completeNativeInitialOutcomes<State: Sendable>(
    _ outcomes: InitialEvaluationOutcomes<State>
) throws -> [State] {
    if let failure = outcomes.firstFailure { throw failure }
    return outcomes.states
}

/// Bind generated addition in library scope, away from caller extensions.
@_documentation(visibility: internal)
@inlinable
public func _nativeIntAdd(_ lhs: Int, _ rhs: Int) throws -> Int {
    try _NativeMachineOperations.add(lhs, rhs)
}

/// Bind the minimum integer literal away from caller member declarations.
@_documentation(visibility: internal)
public func _nativeIntMinimum() -> Int { Int.min }

/// Keep the maximum integer opaque, so Swift does not decide a generated comparison with it at compile time.
@_documentation(visibility: internal)
public func _nativeIntMaximum() -> Int { Int.max }

/// Keep generated collection mutation in library scope, away from caller overloads.
@_documentation(visibility: internal)
@inlinable
public func _appendNativeOutcome<Outcome: Sendable>(_ outcomes: inout [Outcome], _ outcome: Outcome) {
    outcomes.append(outcome)
}

/// Keep generated state conversion in library scope, away from caller overloads.
@_documentation(visibility: internal)
public func _mapNativeOutcomes<Source: Sendable, Result: Sendable>(
    _ outcomes: [Source], _ transform: (Source) -> Result
) -> [Result] {
    outcomes.map(transform)
}

/// Keep generated evaluation failure selection in library scope.
@_documentation(visibility: internal)
@inlinable
public func _firstNativeEvaluationFailure(
    _ failures: [NativeMachineEvaluationError]
) -> NativeMachineEvaluationError? {
    _selectedNativeEvaluationFailure(failures)
}

@usableFromInline
func _selectedNativeEvaluationFailure(_ failures: [NativeMachineEvaluationError]) -> NativeMachineEvaluationError? {
    let index = OutcomeDispatch.firstFailureIndex(count: failures.count)
    return index == 0 ? nil : failures[index - 1]
}

@_documentation(visibility: internal)
public enum _NativeSendOutcome<Snapshot: Sendable>: Sendable {
    case none, one(Snapshot), many

    private mutating func record(_ candidate: Snapshot) {
        let previous: Int = switch self {
        case .none: 0
        case .one: 1
        case .many: 2
        }
        switch OutcomeDispatch.classify(successes: OutcomeDispatch.recordSuccess(previous), failures: 0) {
        case .one: self = .one(candidate)
        case .ambiguous: self = .many
        case .missing, .failed: preconditionFailure("Recording a success must retain at least one outcome.")
        }
    }

    /// The visitor supplies distinct successors. Drain it so a later model failure takes precedence.
    public static func collect(_ visit: ((Snapshot) -> Void) throws -> [NativeMachineEvaluationError]) throws -> Self {
        var result: Self = .none
        // Returning on the first yield would silently commit a success when a later arm fails.
        // [Compiler invariants](../../SwiftTLACompiler/README.md#branch-outcomes)
        let failures = try visit { result.record($0) }
        if let failure = _firstNativeEvaluationFailure(failures) { throw failure }
        return result
    }

    public var isEnabled: Bool {
        if case .none = self { return false }
        return true
    }

    /// The one successor. `reason` says why the step was refused, for the error when there is none.
    public func selected(reason: String) throws -> Snapshot {
        switch self {
        case .none: throw GeneratedMachineError.noMatchingSuccessor(reason: reason)
        case .many: throw GeneratedMachineError.ambiguousAction
        case .one(let first): return first
        }
    }
}

/// Select one generated outcome without calling caller collection overloads.
@_documentation(visibility: internal)
public func _singleNativeOutcome<Outcome: Sendable>(
    _ outcomes: [Outcome], missing: GeneratedMachineError, ambiguous: GeneratedMachineError
) throws -> Outcome {
    switch OutcomeDispatch.classify(successes: outcomes.count, failures: 0) {
    case .missing: throw missing
    case .ambiguous: throw ambiguous
    case .one: return outcomes[0]
    case .failed: preconditionFailure("The supplied outcomes have no failure.")
    }
}

/// The standard library's generator protocol and system generator, named in library scope: a model's own `Swift` type
/// would hide them in generated code.
@_documentation(visibility: internal)
public typealias _NativeRandomNumberGenerator = RandomNumberGenerator
@_documentation(visibility: internal)
public typealias _NativeSystemGenerator = SystemRandomNumberGenerator

/// One of `outcomes`, each equally likely, drawn from `generator`: an application's start of a model with several
/// initial states. None throws `missing`.
@_documentation(visibility: internal)
public func _randomNativeOutcome<Outcome: Sendable>(
    _ outcomes: [Outcome], missing: GeneratedMachineError, using generator: inout some RandomNumberGenerator
) throws -> Outcome {
    switch OutcomeDispatch.classify(successes: outcomes.count, failures: 0) {
    case .missing: throw missing
    case .one: return outcomes[0]
    case .ambiguous: return outcomes[Int.random(in: 0..<outcomes.count, using: &generator)]
    case .failed: preconditionFailure("The supplied outcomes have no failure.")
    }
}

/// Bind formal integer construction in library scope, away from caller extensions.
@_documentation(visibility: internal)
public func _nativeFormalInt(_ value: Int) -> TLAValue { .int(value) }

/// Bind raw formal string construction in library scope without normalization.
@_documentation(visibility: internal)
public func _nativeFormalString(_ value: String) -> TLAValue { .string(value) }

/// A formal string read into a generated machine, in Unicode NFC so Swift equality on it is formal equality.
public func _nativeSwiftString(_ value: String) -> String {
    value.utf8.allSatisfy { $0 < 0x80 } ? value : value.precomposedStringWithCanonicalMapping
}

/// Bind Swift's canonical String equality in library scope, away from caller overloads.
@_documentation(visibility: internal)
@inlinable public func _nativeAuthoredStringsEqual(_ lhs: String, _ rhs: String) -> Bool { lhs == rhs }

/// Validate generated projections in library scope, away from caller initializers.
@_documentation(visibility: internal)
public func _nativeFormalProjection(_ entries: [TLAStateProjection.Entry]) throws -> TLAStateProjection {
    try TLAStateProjection(validating: entries)
}

/// Validate formal token names in library scope, away from caller initializers.
@_documentation(visibility: internal)
public func _nativeFormalProjectionToken(validating identifier: String) -> TLAStateProjection.Token? {
    TLAStateProjection.Token(validating: identifier)
}

/// Keep formal token indexing in library scope, away from caller subscripts.
@_documentation(visibility: internal)
public func _nativeFormalProjectionToken(
    _ tokens: [TLAStateProjection.Token], at index: Int
) -> TLAStateProjection.Token {
    tokens[index]
}

/// Keep projection entry construction in library scope, preserving its token and value.
@_documentation(visibility: internal)
public func _nativeFormalProjectionEntry(
    _ tokens: [TLAStateProjection.Token], at index: Int, value: TLAValue
) -> TLAStateProjection.Entry {
    TLAStateProjection.Entry(token: _nativeFormalProjectionToken(tokens, at: index), value: value)
}

/// Keep generated failure construction independent of caller initializers and Optional operations.
@_documentation(visibility: internal)
public func _nativeInitialFailure(
    _ ordinal: Int?, failure: NativeMachineEvaluationError,
    projectingBefore: @escaping @Sendable () throws -> TLAStateProjection
) -> InitialEvaluationFailure {
    let site: InitialEvaluationFailure.Site = if let ordinal { .initializer(ordinal) } else { .selectedInvariant }
    return InitialEvaluationFailure(site: site, failure: failure, projectingBefore: projectingBefore)
}

/// Keep generated Int selection independent of caller Boolean and equality overloads.
@_documentation(visibility: internal)
public func _nativeIntInitialMatches(_ selected: Int?, _ value: Int) -> Bool {
    guard let selected else { return true }
    return selected == value
}

/// Handle a model failure within one initial branch without abandoning other branches.
/// Enumeration, capacity, call-depth and missing-context errors propagate without a completed branch result.
@_documentation(visibility: internal)
public func _visitNativeInitialBranch(
    _ visit: () throws -> Void,
    onEvaluationFailure: (NativeMachineEvaluationError) -> Void
) throws {
    do {
        try visit()
    } catch let failure as NativeMachineEvaluationError {
        guard failure.isModelEvaluationFailure else { throw failure }
        onEvaluationFailure(failure)
    } catch let failure as EvalError {
        guard let native = failure.nativeFailure else { throw failure }
        guard native.isModelEvaluationFailure else { throw failure }
        onEvaluationFailure(native)
    }
}

/// Value operations emitted by the native machine generator.
@_documentation(visibility: internal)
public enum _NativeMachineOperations: Sendable {
    // A nested model type can hide the Swift module from generated identity witnesses.
    public typealias StateHasher = Swift.Hasher
    public typealias CaseIndex = Swift.Int
    public typealias Equality = Swift.Bool
    /// The successors one step has already produced, keyed by snapshot equality.
    ///
    /// Each candidate is hashed at most once and its hash is kept, so the table grows without
    /// hashing earlier candidates again. Equality is evaluated only between candidates with equal
    /// hashes. A step with one candidate hashes nothing: the first candidate is hashed when a
    /// second one arrives. Up to `linearLimit` candidates are found by scanning the kept hashes;
    /// past that an open-addressed index over the kept hashes is used.
    public struct CandidateSet<Candidate: Hashable> {
        @usableFromInline package static var linearLimit: Int { 8 }
        /// The only candidate so far, not yet hashed.
        @usableFromInline package var unhashed: Candidate?
        @usableFromInline package var hashes: [Int] = []
        @usableFromInline package var candidates: [Candidate] = []
        /// Empty while the hashes are scanned; otherwise a power-of-two table of candidate index + 1, 0 when free.
        @usableFromInline package var slots: [Int] = []

        @inlinable
        public init() {}

        /// Returns true when no equal candidate was inserted before; the set then keeps `candidate`.
        @inlinable
        public mutating func insert(_ candidate: Candidate) -> Bool {
            if let only = unhashed {
                unhashed = nil
                hashes.reserveCapacity(Self.linearLimit)
                candidates.reserveCapacity(Self.linearLimit)
                hashes.append(only.hashValue)
                candidates.append(only)
            } else if _CandidateIndexPolicy.keepsUnhashed(hasUnhashed: false, hashedCount: candidates.count) {
                unhashed = candidate
                return true
            }
            let hash = candidate.hashValue
            if slots.isEmpty {
                for index in hashes.indices where _CandidateIndexPolicy.compares(storedHash: hashes[index], hash: hash)
                    && candidates[index] == candidate {
                    return false
                }
                hashes.append(hash)
                candidates.append(candidate)
                if _CandidateIndexPolicy.usesSlots(candidateCount: candidates.count, linearLimit: Self.linearLimit) { rebuildSlots() }
                return true
            }
            var slot = _CandidateIndexPolicy.firstSlot(hash: hash, capacity: slots.count)
            while _CandidateIndexPolicy.occupied(slots[slot]) {
                let index = slots[slot] - 1
                if _CandidateIndexPolicy.compares(storedHash: hashes[index], hash: hash) && candidates[index] == candidate { return false }
                slot = _CandidateIndexPolicy.nextSlot(position: slot, capacity: slots.count)
            }
            hashes.append(hash)
            candidates.append(candidate)
            if _CandidateIndexPolicy.grows(candidateCount: candidates.count, capacity: slots.count) {
                rebuildSlots()
            } else {
                slots[slot] = candidates.count
            }
            return true
        }

        /// Places every kept hash in a table at most half full; candidates are not hashed again.
        @inlinable
        package mutating func rebuildSlots() {
            let capacity = _CandidateIndexPolicy.capacityFor(candidateCount: candidates.count,
                from: _CandidateIndexPolicy.startingCapacity(existing: slots.count, linearLimit: Self.linearLimit))
            slots = Array(repeating: 0, count: capacity)
            for index in hashes.indices {
                var slot = _CandidateIndexPolicy.firstSlot(hash: hashes[index], capacity: capacity)
                while _CandidateIndexPolicy.occupied(slots[slot]) { slot = _CandidateIndexPolicy.nextSlot(position: slot, capacity: capacity) }
                slots[slot] = index + 1
            }
        }

    }

    public static let maximumRecursiveDepth = 4_096

    /// Keep the first representative of each equivalence class in input order.
    @inlinable
    public static func distinctMembers<Element: Sendable>(
        _ members: [Element], orderedBy precedes: (Element, Element) -> Bool
    ) -> [Element] {
        var result: [Element] = []
        for member in members where firstMatchingIndex(result, satisfying: { !precedes($0, member) && !precedes(member, $0) }) == nil {
            result.append(member)
        }
        return result
    }

    public static func initialCandidates<Value: Sendable>(
        selecting selected: Value?, enumerate: () throws -> [Value], contains: (Value) throws -> Bool
    ) throws -> [Value] {
        let matches = try selected.map(contains) ?? false
        switch OutcomeDispatch.initialSelection(selected: selected != nil, matches: matches) {
        case .enumerate: return try enumerate()
        case .one:
            guard let selected else { preconditionFailure("The selected initial value is missing.") }
            return [selected]
        case .empty: return []
        }
    }

    /// Checks the authored value before a caller-provided snapshot enters a tuple VIEW.
    @_documentation(visibility: internal)
    public static func _validateViewInitialValue<Value: TLAValueType>(_ value: Value, path: String) throws {
        guard value.sourceIssue == nil else { throw TLAStateProjectionDiagnostic.invalidValue(path: path) }
    }

    /// Converts a value between two Swift representations of one formal type.
    ///
    /// A value of the target's own Swift type is returned as it is. Any other
    /// value is read back from its formal value and must keep that value.
    public static func checkedProjection<Source: TLAValueType, Target: TLAValueType>(
        _ source: Source
    ) throws -> Target {
        guard source.sourceIssue == nil else {
            throw TLAStateProjectionDiagnostic.invalidValue(path: String(reflecting: Source.self))
        }
        if Source.self == Target.self, let same = source as? Target { return same }
        let formal = source.tlaValue
        guard let target = Target(formalValue: formal), target.preservesFormalValue(formal) else {
            throw TLAStateProjectionDiagnostic.invalidValue(path: String(reflecting: Target.self))
        }
        return target
    }

    /// Re-labels a native dictionary whose keys and values keep their Swift types
    /// and change only their declared identity.
    ///
    /// Two distinct source keys that the target key identity treats as equal
    /// are rejected, as the formal read-back rejects them.
    public static func checkedProjection<SourceKey, SourceValue, TargetKey, TargetValue>(
        _ source: _NativeDictionary<SourceKey, SourceValue>
    ) throws -> _NativeDictionary<TargetKey, TargetValue>
    where SourceKey.IdentifiedValue == TargetKey.IdentifiedValue,
          SourceValue.IdentifiedValue == TargetValue.IdentifiedValue,
          SourceKey.IdentifiedValue: TLAValueType, SourceValue.IdentifiedValue: TLAValueType {
        guard source.sourceIssue == nil else {
            throw TLAStateProjectionDiagnostic.invalidValue(path: String(reflecting: _NativeDictionary<SourceKey, SourceValue>.self))
        }
        if SourceKey.self == TargetKey.self, SourceValue.self == TargetValue.self,
           let same = source as? _NativeDictionary<TargetKey, TargetValue> { return same }
        guard let target = _NativeDictionary<TargetKey, TargetValue>(relabeling: source) else {
            throw TLAStateProjectionDiagnostic.invalidValue(
                path: String(reflecting: _NativeDictionary<TargetKey, TargetValue>.self))
        }
        return target
    }

    /// Re-labels a native set whose members keep their Swift type and change only
    /// their declared identity.
    ///
    /// Two distinct source members that the target identity treats as equal are
    /// rejected, as the formal read-back rejects them.
    public static func checkedProjection<SourceMember, TargetMember>(
        _ source: _NativeSet<SourceMember>
    ) throws -> _NativeSet<TargetMember>
    where SourceMember.IdentifiedValue == TargetMember.IdentifiedValue, SourceMember.IdentifiedValue: TLAValueType {
        guard source.sourceIssue == nil else {
            throw TLAStateProjectionDiagnostic.invalidValue(path: String(reflecting: _NativeSet<SourceMember>.self))
        }
        if SourceMember.self == TargetMember.self, let same = source as? _NativeSet<TargetMember> { return same }
        guard let target = _NativeSet<TargetMember>(relabeling: source) else {
            throw TLAStateProjectionDiagnostic.invalidValue(path: String(reflecting: _NativeSet<TargetMember>.self))
        }
        return target
    }

    /// The author's `Swift.String` for a formal string a record field stores as `String`.
    ///
    /// A Swift string reads back in canonical composition, so a formal string that is not composed
    /// that way has no `String` that keeps it, and is rejected.
    public static func authoredString(_ value: _NativeString) throws -> String {
        let text = value.formalString
        guard text.precomposedStringWithCanonicalMapping.utf8.elementsEqual(text.utf8) else {
            throw TLAStateProjectionDiagnostic.invalidValue(path: "Swift.String")
        }
        return text
    }

    /// Convert just the keys of a dictionary whose values already have the computed storage type.
    @_documentation(visibility: internal)
    public static func formalStringKeyedDictionary<Value>(_ source: [String: Value]) throws -> [_NativeString: Value] {
        try projectingDictionaryKeys(source) { _NativeString(sourceString: $0) }
    }

    /// Keep a formal dictionary's keys only when the authored String keys preserve them.
    @_documentation(visibility: internal)
    public static func authoredStringKeyedDictionary<Value>(_ source: [_NativeString: Value]) throws -> [String: Value] {
        try projectingDictionaryKeys(source) { try? authoredString($0) }
    }

    private static func projectingDictionaryKeys<SourceKey: Hashable, TargetKey: Hashable, Value>(
        _ source: [SourceKey: Value], key: (SourceKey) -> TargetKey?
    ) throws -> [TargetKey: Value] {
        var target = [TargetKey: Value](minimumCapacity: source.count)
        for (original, value) in source {
            guard let converted = key(original), target.updateValue(value, forKey: converted) == nil else {
                throw TLAStateProjectionDiagnostic.invalidValue(path: String(reflecting: [TargetKey: Value].self))
            }
        }
        return target
    }

    /// The author's Swift `Set` for a set computed with formal identity, which a record field stores as `Set`.
    ///
    /// Two members the formal identity keeps apart and Swift equality merges are rejected.
    public static func authoredSet<Identity: _NativeSetIdentity>(_ value: _NativeSet<Identity>) throws -> Set<Identity.IdentifiedValue>
    where Identity.IdentifiedValue: Hashable {
        let members = Set(value)
        guard members.count == value.count else {
            throw TLAStateProjectionDiagnostic.invalidValue(path: String(reflecting: Set<Identity.IdentifiedValue>.self))
        }
        return members
    }

    /// A concrete model value mapped to the abstract model's case with the same formal name.
    public static func refinementRawValue<Target: RawRepresentable>(_ name: Target.RawValue) throws -> Target {
        guard let value = Target(rawValue: name) else {
            throw TLAStateProjectionDiagnostic.invalidValue(path: String(reflecting: Target.self))
        }
        return value
    }

    public static func stringSet<Element: Hashable>() throws -> Set<Element> {
        throw NativeMachineEvaluationError.nonEnumerableStringDomain
    }

    /// Every value of the type a check names for a model's type parameter: its cases, when it lists them.
    public static func typeParameterValues<Key: TLAKey>(of type: Key.Type) throws -> Set<Key> {
        func cases<Listed: CaseIterable>(_ listed: Listed.Type) -> [Any] { listed.allCases.map { $0 } }
        guard let listed = type as? any CaseIterable.Type else { throw NativeMachineEvaluationError.nonEnumerableKeyDomain }
        return Set(cases(listed).compactMap { $0 as? Key })
    }

    public static func integerSet() throws -> Set<Int> {
        throw NativeMachineEvaluationError.nonEnumerableIntegerDomain
    }

    @inlinable
    public static func add(_ lhs: Int, _ rhs: Int) throws -> Int {
        try checked(lhs.addingReportingOverflow(rhs), operation: .addition, operands: [lhs, rhs])
    }

    @inlinable
    public static func subtract(_ lhs: Int, _ rhs: Int) throws -> Int {
        try checked(lhs.subtractingReportingOverflow(rhs), operation: .subtraction, operands: [lhs, rhs])
    }

    @inlinable
    public static func multiply(_ lhs: Int, _ rhs: Int) throws -> Int {
        try checked(lhs.multipliedReportingOverflow(by: rhs), operation: .multiplication, operands: [lhs, rhs])
    }

    public static func swiftQuotient(_ dividend: Int, _ divisor: Int) throws -> Int {
        guard divisor != 0 else { throw NativeMachineEvaluationError.divisionByZero }
        return try checked(
            dividend.dividedReportingOverflow(by: divisor), operation: .division, operands: [dividend, divisor]
        )
    }

    public static func swiftRemainder(_ dividend: Int, _ divisor: Int) throws -> Int {
        guard divisor != 0 else { throw NativeMachineEvaluationError.divisionByZero }
        return try checked(
            dividend.remainderReportingOverflow(dividingBy: divisor), operation: .remainder, operands: [dividend, divisor]
        )
    }

    public static func divide(_ dividend: Int, _ divisor: Int) throws -> Int {
        let quotient = try swiftQuotient(dividend, divisor)
        // A nonzero remainder with opposite signs rounds the quotient down.
        // Such a quotient cannot be Int.min, so subtracting one is representable.
        return (dividend < 0) != (divisor < 0) && dividend % divisor != 0 ? quotient - 1 : quotient
    }

    public static func modulo(_ dividend: Int, _ divisor: Int) throws -> Int {
        guard divisor != 0 else { throw NativeMachineEvaluationError.divisionByZero }
        guard divisor > 0 else { throw NativeMachineEvaluationError.negativeModuloDivisor(divisor) }
        let remainder = dividend % divisor
        return remainder < 0 ? remainder + divisor : remainder
    }

    public static func negate(_ operand: Int) throws -> Int {
        try checked(0.subtractingReportingOverflow(operand), operation: .negation, operands: [operand])
    }

    public static func sum(_ values: [Int]) throws -> Int {
        let operands = values.sorted()
        var fold = try NumericFold.Machine.makeMachine(configuration: .init(
            operands: operands, minimum: Int.min, maximum: Int.max))
        _ = try withoutPicking { try fold.runToCompletion(maximumSteps: NumericFold.steps(for: operands.count, cap: Int.max)) }
        guard !fold.state.overflow else {
            throw NativeMachineEvaluationError.integerOverflow(.summation, operands: operands)
        }
        return fold.state.total
    }

    public static func integerRange(_ lower: Int, _ upper: Int) throws -> Set<Int> {
        guard let bounds = try integerRangeBounds(lower, upper) else { return [] }
        return Set(bounds)
    }

    public static func integerRangeBounds(_ lower: Int, _ upper: Int) throws -> ClosedRange<Int>? {
        switch FiniteDomainOperations.rangeDisposition(lower: lower, upper: upper, maximum: Int.max) {
        case .empty: return nil
        case .finite: return lower...upper
        case .overflow:
            throw NativeMachineEvaluationError.collectionCardinalityOverflow(.integerRange, operands: [lower, upper])
        }
    }

    public static func sequenceSet<Element: Hashable & Sendable>(_ values: Set<Element>) throws -> Set<[Element]> {
        try sequenceSet(values, forming: Set<[Element]>.self)
    }

    public static func sequenceSet<Values: Collection & Sendable, Result: SetAlgebra & Sendable>(
        _ values: Values, forming: Result.Type
    ) throws -> Result where Values.Element: Sendable, Result.Element == [Values.Element] {
        guard FiniteDomainOperations.canEnumerateSequences(empty: values.isEmpty) else {
            throw NativeMachineEvaluationError.nonEnumerableSequenceDomain
        }
        return Result([[]])
    }

    public static func powerSet<Element: Hashable & Sendable>(_ values: Set<Element>) throws -> Set<Set<Element>> {
        try powerSet(values, forming: Set<Set<Element>>.self)
    }

    public static func powerSet<Values: Collection & SetAlgebra & Sendable, Result: SetAlgebra & Sendable>(
        _ values: Values, forming: Result.Type
    ) throws -> Result where Result.Element == Values {
        let cardinality = FiniteDomainOperations.cardinality(dimensions: values.count, radix: 2, limit: Int.max)
        guard cardinality >= 0 else {
            throw NativeMachineEvaluationError.powerSetTooLarge(actualCount: values.count, maximumCount: Int.bitWidth - 2)
        }
        let members = Array(values)
        var subsets: [Values] = []
        subsets.reserveCapacity(cardinality)
        ChoiceEnumeration.forEachCombination(sizes: Array(repeating: 2, count: members.count), cardinality: cardinality) { script in
            subsets.append(Values(FiniteDomainOperations.includedIndices(script: script).map { members[$0] }))
        }
        return Result(subsets)
    }

    public static func functionSet<Key: Hashable & Sendable, Value: Hashable & Sendable>(
        _ domain: Set<Key>, _ range: Set<Value>
    ) throws -> Set<[Key: Value]> {
        try enumerateFunctions(domain, range, forming: Set<[Key: Value]>.self)
    }

    public static func functionSet<Domain: Collection & Sendable, Range: Collection & Sendable, Result: SetAlgebra & Sendable>(
        _ domain: Domain, _ range: Range, forming: Result.Type
    ) throws -> Result where Domain.Element: Sendable, Range.Element: Sendable,
        Result.Element: _NativeFiniteFunction & Sendable,
        Result.Element.Key == Domain.Element, Result.Element.Value == Range.Element {
        let (keys, values) = functionInputs(domain, range, forming: forming)
        return try enumerateFunctions(keys, values, forming: forming)
    }

    private static func functionInputs<Domain: Collection, Range: Collection, Result: SetAlgebra>(
        _ domain: Domain, _ range: Range, forming: Result.Type
    ) -> (Result.Element.KeySet, [Range.Element]) where Result.Element: _NativeFiniteFunction,
        Result.Element.Key == Domain.Element, Result.Element.Value == Range.Element {
        let keys = Result.Element.KeySet(domain)
        guard let key = keys.first else { return (keys, []) }
        // One-key functions compare range values using the modeled result identity.
        var seen = Result()
        return (keys, range.filter { value in
            var function = Result.Element()
            function.updateValue(value, forKey: key)
            return seen.insert(function).inserted
        })
    }

    private static func enumerateFunctions<Range: Collection, Result: SetAlgebra>(
        _ domain: Result.Element.KeySet, _ range: Range, forming: Result.Type
    ) throws -> Result where Result.Element: _NativeFiniteFunction, Range.Element == Result.Element.Value {
        let cardinality = FiniteDomainOperations.cardinality(dimensions: domain.count, radix: range.count, limit: Int.max)
        guard cardinality >= 0 else {
            throw NativeMachineEvaluationError.collectionCardinalityOverflow(.functionSet, operands: [domain.count, range.count])
        }
        let keys = Array(domain), values = Array(range)
        var functions: [Result.Element] = []
        functions.reserveCapacity(cardinality)
        // The last key changes fastest, the order the nested Cartesian product originally had.
        ChoiceEnumeration.forEachCombination(sizes: Array(repeating: values.count, count: keys.count), cardinality: cardinality) { script in
            var function = Result.Element()
            for (key, digit) in zip(keys, script) { function.updateValue(values[digit], forKey: key) }
            functions.append(function)
        }
        return Result(functions)
    }

    public static func randomSubset<Values: Collection & SetAlgebra & Sendable>(
        upTo count: Int, from values: Values
    ) throws -> Values {
        try validateRandomSubsetCount(count)
        return Values(values.shuffled().prefix(FiniteDomainOperations.subsetCount(requested: count, available: values.count)))
    }

    public static func randomSubsetInitialSupport<Values: Collection & SetAlgebra & Sendable>(
        upTo count: Int, from values: Values
    ) throws -> Values {
        try validateRandomSubsetCount(count)
        return FiniteDomainOperations.sampling(requested: count, cardinality: values.count) == .empty ? Values() : values
    }

    public static func randomFunctionInitialSupport<Key: Hashable & Sendable, Value: Hashable & Sendable>(
        upTo count: Int, from domain: Set<Key>, to range: Set<Value>
    ) throws -> Set<[Key: Value]> {
        try randomFunctionInitialSupport(upTo: count, from: domain, to: range, forming: Set<[Key: Value]>.self)
    }

    public static func randomFunctionInitialSupport<Domain: Collection & Sendable, Range: Collection & Sendable, Result: SetAlgebra & Sendable>(
        upTo count: Int, from domain: Domain, to range: Range, forming: Result.Type
    ) throws -> Result where Domain.Element: Sendable, Range.Element: Sendable,
        Result.Element: _NativeFiniteFunction & Sendable,
        Result.Element.Key == Domain.Element, Result.Element.Value == Range.Element {
        try validateRandomSubsetCount(count)
        guard count > 0 else { return Result() }
        let (keys, values) = functionInputs(domain, range, forming: forming)
        let maximum = 1_000_000
        let cardinality = FiniteDomainOperations.cardinality(dimensions: keys.count, radix: values.count, limit: Int.max)
        guard cardinality >= 0 && cardinality <= maximum else {
            throw ExplorationError.initialStateLimitExceeded(
                actualCount: cardinality < 0 ? Int.max : cardinality, maximumCount: maximum)
        }
        return try enumerateFunctions(keys, values, forming: forming)
    }

    public static func validateRandomSubsetCount(_ count: Int) throws {
        guard FiniteDomainOperations.validRequest(count) else { throw NativeMachineEvaluationError.invalidRandomSubsetCount(count) }
    }

    public static func randomElement<Values: Collection & SetAlgebra & Sendable>(
        from values: Values
    ) throws -> Values.Element {
        guard let value = values.randomElement() else {
            throw NativeMachineEvaluationError.emptyRandomElementDomain
        }
        return value
    }

    public static func randomFunctionSubset<Key: Hashable & Sendable, Value: Hashable & Sendable>(
        upTo count: Int, from domain: Set<Key>, to range: Set<Value>
    ) throws -> Set<[Key: Value]> {
        try randomFunctionSubset(upTo: count, from: domain, to: range, forming: Set<[Key: Value]>.self)
    }

    public static func randomFunctionSubset<Domain: Collection & Sendable, Range: Collection & Sendable, Result: SetAlgebra & Collection & Sendable>(
        upTo count: Int, from domain: Domain, to range: Range, forming: Result.Type
    ) throws -> Result where Domain.Element: Sendable, Range.Element: Sendable,
        Result.Element: _NativeFiniteFunction & Sendable,
        Result.Element.Key == Domain.Element, Result.Element.Value == Range.Element {
        try validateRandomSubsetCount(count)
        guard count > 0 else { return Result() }
        let (keys, values) = functionInputs(domain, range, forming: forming)
        let cardinality = FiniteDomainOperations.cardinality(dimensions: keys.count, radix: values.count, limit: count)
        switch FiniteDomainOperations.sampling(requested: count, cardinality: cardinality) {
        case .empty: return Result()
        case .enumerate: return try enumerateFunctions(keys, values, forming: forming)
        case .draw: break
        }

        var chosen = Result()
        while FiniteDomainOperations.needsSample(requested: count, picked: chosen.count) {
            try Task<Never, Never>.checkCancellation()
            var function = Result.Element()
            for key in keys { function.updateValue(values.randomElement()!, forKey: key) }
            chosen.insert(function)
        }
        return chosen
    }

    /// The generator supplies structural order so CHOOSE remains deterministic.
    public static func choose<Element: Sendable>(
        _ orderedValues: [Element], satisfying predicate: (Element) throws -> Bool
    ) throws -> Element {
        guard let index = try firstMatchingIndex(orderedValues, satisfying: predicate) else {
            throw NativeMachineEvaluationError.noSatisfyingChoice
        }
        if ChoiceAmbiguity.isWatching, try orderedValues[(index + 1)...].contains(where: predicate) {
            ChoiceAmbiguity.recordAmbiguous()
        }
        return orderedValues[index]
    }

    @usableFromInline
    package static func firstMatchingIndex<Element>(_ values: [Element], satisfying predicate: (Element) throws -> Bool) rethrows -> Int? {
        var position = 0
        while true {
            let matches = position < values.count ? try predicate(values[position]) : false
            switch OrderedSelection.decision(position: position, count: values.count, matches: matches) {
            case .advance: position += 1
            case .selected: return position
            case .exhausted: return nil
            }
        }
    }

    /// The zero-based offsets of the sequence `[i \in 1..length |-> ...]`: none when `length < 1`.
    @inlinable
    public static func sequenceOffsets(length: Int) -> Range<Int> {
        0..<Swift.max(0, length)
    }

    @inlinable
    public static func sequenceElements<Element: Sendable>(_ function: [Int: Element]) throws -> [Element] {
        try (0..<function.count).map { offset in
            guard let element = function[offset + 1] else {
                throw NativeMachineEvaluationError.invalidSequenceDomain(keys: function.keys.sorted())
            }
            return element
        }
    }

    @inlinable
    public static func sequenceElements<Element: Hashable & Sendable>(_ function: ZeroBasedSequence<Element>) throws -> [Element] {
        try sequenceElements(function._indexedValues)
    }

    @inlinable
    public static func sequenceElement<Element: Sendable>(_ sequence: [Element], at index: Int) throws -> Element {
        guard index >= 1, index <= sequence.count else {
            throw NativeMachineEvaluationError.indexOutOfBounds(index: index, count: sequence.count)
        }
        return sequence[index - 1]
    }

    @inlinable
    public static func sequenceAppend<Element: Sendable>(_ sequence: [Element], _ element: Element) -> [Element] {
        var result = sequence
        result.append(element)
        return result
    }

    @inlinable
    public static func sequenceConcatenate<Element: Sendable>(_ left: [Element], _ right: [Element]) -> [Element] {
        var result = left
        result.append(contentsOf: right)
        return result
    }

    @inlinable
    public static func sequenceRemoving<Element: Sendable>(_ sequence: [Element], at index: Int) throws -> [Element] {
        guard index >= 1, index <= sequence.count else {
            throw NativeMachineEvaluationError.indexOutOfBounds(index: index, count: sequence.count)
        }
        var result = sequence
        result.remove(at: index - 1)
        return result
    }

    /// A one-based index a sequence of `count` elements can read or write. Any other index is an error.
    @inlinable
    public static func checkSequenceIndex(_ index: Int, count: Int) throws {
        guard index >= 1, index <= count else {
            throw NativeMachineEvaluationError.indexOutOfBounds(index: index, count: count)
        }
    }

    /// Puts a value in at a one-based index, before the element there. The index one past the end puts the value last.
    @inlinable
    public static func sequenceInserting<Element: Sendable>(
        _ sequence: [Element], at index: Int, value: Element
    ) throws -> [Element] {
        try checkSequenceIndex(index, count: sequence.count + 1)
        var result = sequence
        result.insert(value, at: index - 1)
        return result
    }

    /// Replaces the element at a one-based index. An index outside the sequence is an error, as it is for a read.
    @inlinable
    public static func sequenceReplacing<Element: Sendable>(
        _ sequence: [Element], at index: Int, with value: Element
    ) throws -> [Element] {
        try checkSequenceIndex(index, count: sequence.count)
        var result = sequence
        result[index - 1] = value
        return result
    }

    /// Exchanges the elements at two one-based indices. The first index is checked before the second.
    @inlinable
    public static func sequenceSwapping<Element: Sendable>(
        _ sequence: [Element], at first: Int, and second: Int
    ) throws -> [Element] {
        try checkSequenceIndex(first, count: sequence.count)
        try checkSequenceIndex(second, count: sequence.count)
        var result = sequence
        result.swapAt(first - 1, second - 1)
        return result
    }

    @inlinable
    public static func sequencePrefix<Element: Sendable>(_ sequence: [Element], length: Int) throws -> [Element] {
        guard length <= sequence.count else {
            throw NativeMachineEvaluationError.indexOutOfBounds(index: length, count: sequence.count)
        }
        return Array(sequence.prefix(Swift.max(0, length)))
    }

    @inlinable
    public static func sequenceFunctionValue<Element: Sendable>(at index: Int, in sequence: [Element]) throws -> Element {
        do { return try sequenceElement(sequence, at: index) }
        catch NativeMachineEvaluationError.indexOutOfBounds {
            throw NativeMachineEvaluationError.tupleIndexOutsideDomain(index)
        }
    }

    @inlinable
    public static func sequenceHead<Element: Sendable>(_ sequence: [Element]) throws -> Element {
        guard !sequence.isEmpty else { throw NativeMachineEvaluationError.emptySequence }
        return sequence[sequence.startIndex]
    }

    @inlinable
    public static func sequenceTail<Element: Sendable>(_ sequence: [Element]) throws -> [Element] {
        guard !sequence.isEmpty else { throw NativeMachineEvaluationError.emptySequence }
        return Array(sequence.dropFirst())
    }

    @inlinable
    public static func sequenceDomain<Element: Sendable>(_ sequence: [Element]) -> Set<Int> {
        Set(sequence.indices.map { $0 + 1 })
    }

    @inlinable
    public static func sequenceUpdated<Element: Sendable>(_ sequence: [Element], at index: Int, to value: Element) -> [Element] {
        guard index >= 1, index <= sequence.count else { return sequence }
        var updated = sequence
        updated[index - 1] = value
        return updated
    }

    @inlinable
    public static func functionValue<Function: _NativeFunctionStorage & Sendable>(
        at key: Function.Key, in function: Function
    ) throws -> Function.Value {
        guard let value = function[key] else { throw NativeMachineEvaluationError.functionArgumentOutsideDomain }
        return value
    }

    @inlinable
    public static func functionDomain<Key: Hashable & Sendable, Value: Sendable>(_ function: [Key: Value]) -> Set<Key> {
        Set(function.keys)
    }

    public static func functionDomain<Value: Hashable>(_ function: ZeroBasedSequence<Value>) -> Set<Int> {
        Set(function.keys)
    }

    @inlinable
    public static func functionDomain<KeyIdentity: _NativeSetIdentity, ValueIdentity: _NativeSetIdentity>(
        _ function: _NativeDictionary<KeyIdentity, ValueIdentity>
    ) -> _NativeSet<KeyIdentity> {
        function.keys
    }

    @inlinable
    public static func functionUpdated<Function: _NativeFunctionStorage & Sendable>(
        _ function: Function, at key: Function.Key, to value: Function.Value
    ) -> Function {
        guard function[key] != nil else { return function }
        var updated = function
        updated[key] = value
        return updated
    }

    /// Whether `key` is in the function's domain.
    @inlinable
    public static func functionDomain<Function: _NativeFunctionStorage & Sendable>(
        _ function: Function, contains key: Function.Key
    ) -> Bool {
        function[key] != nil
    }

    /// The function that maps `key` to `value`, whether or not `key` was in its domain.
    @inlinable
    public static func functionInserting<Function: _NativeFunctionStorage & Sendable>(
        _ function: Function, key: Function.Key, value: Function.Value
    ) -> Function {
        var updated = function
        updated.updateValue(value, forKey: key)
        return updated
    }

    /// The function without `key` in its domain. An absent key leaves it unchanged.
    @inlinable
    public static func functionRemoving<Function: _NativeFunctionStorage & Sendable>(
        _ function: Function, key: Function.Key
    ) -> Function {
        guard function[key] != nil else { return function }
        var updated = function
        updated[key] = nil
        return updated
    }

    @inlinable
    public static func functionUpdatedIfChanged<Key: Hashable & Sendable, Value: Equatable & Sendable>(
        _ function: [Key: Value], at key: Key, to value: Value
    ) -> [Key: Value] {
        var updated = function
        guard let index = updated.index(forKey: key), updated.values[index] != value else { return function }
        updated.values[index] = value
        return updated
    }

    @inlinable
    package static func checked(
        _ result: (partialValue: Int, overflow: Bool),
        operation: NativeMachineEvaluationError.IntegerOperation,
        operands: @autoclosure () -> [Int]
    ) throws -> Int {
        guard !result.overflow else { throw NativeMachineEvaluationError.integerOverflow(operation, operands: operands()) }
        return result.partialValue
    }
}

extension _NativeMachineOperations.CandidateSet: Sendable where Candidate: Sendable {}

/// Sums a function over a finite domain. Opposite signs cancel before the final
/// addition so a representable sum does not depend on the set's iteration order.
public func sum<Key: Hashable>(_ function: [Key: Int], over domain: Set<Key>) -> Int {
    let values = domain.map { key -> Int in
        guard let value = function[key] else { preconditionFailure("Missing summation key") }
        return value
    }
    do {
        return try _NativeMachineOperations.sum(values)
    } catch {
        preconditionFailure("Integer sum outside the representable range")
    }
}
