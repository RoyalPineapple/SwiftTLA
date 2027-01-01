public struct PublicActionResult: Codable, Sendable {
    public enum Verdict: String, Codable, Sendable { case passed, failed, invalidStart }
    public let name: String
    public let verdict: Verdict
    public let detail: String
}

/// A selected interaction failed on the exploration-only result API.
public struct PublicActionCheckFailure: Error, Sendable, CustomStringConvertible {
    public let result: PublicActionResult
    public var description: String { "\(result.name): \(result.detail)" }
}

/// The generated model supplies its own State and Action as the generic arguments.
public struct PublicActionExpectation<State: Sendable, Action: Sendable>: Sendable {
    /// How a public send fails without a fault: the model refuses it, and `reason` says why.
    public enum Rejection: Equatable, Sendable {
        case noMatchingSuccessor(reason: String)
    }

    private enum Outcome: Sendable {
        case state(State)
        case rejection(Rejection)
        case evaluation(NativeMachineEvaluationError)
    }

    public let reference: PropertyReference
    private let action: Action
    private let start: State
    private let expected: Outcome

    private init(_ name: String, _ action: Action, _ start: State, _ expected: Outcome) {
        reference = PropertyReference(name: name)
        self.action = action
        self.start = start
        self.expected = expected
    }

    /// Passes when `state` is one of the states that sending `action` from `start` can produce.
    public init(_ name: String = "", sending action: Action, from start: State, toProduce state: State) {
        self.init(name, action, start, .state(state))
    }

    public init(_ name: String = "", sending action: Action, from start: State, toFailWith rejection: Rejection) {
        self.init(name, action, start, .rejection(rejection))
    }

    public init(_ name: String = "", sending action: Action, from start: State, toFailWith error: NativeMachineEvaluationError) {
        self.init(name, action, start, .evaluation(error))
    }

    @_documentation(visibility: internal)
    public static func _formalContracts(_ expectations: [Self], project: (State) throws -> TLAStateProjection,
                                        call: (Action) throws -> FormalActionCall) throws -> [FormalPublicActionContract] {
        try expectations.map { try $0._formalContract(state: project, call: call) }
    }

    @_documentation(visibility: internal)
    public static func _checkAll(_ expectations: [Self], make: (State) throws -> State) -> [PublicActionResult]
    where State: _PublicActionChecking, State.Action == Action {
        expectations.map {
            $0._check(make: make, send: { try $0._sendOutcomes($1) }, state: { $0 }, same: State._sameFields)
        }
    }

    /// Projects the same authored operands that the native check passes to public send.
    @_documentation(visibility: internal)
    public func _formalContract(state: (State) throws -> TLAStateProjection,
                                call: (Action) throws -> FormalActionCall) throws -> FormalPublicActionContract {
        let target: TLAStateProjection?
        var overflow: (operation: NativeMachineEvaluationError.IntegerOperation, operands: [Int])? = nil
        switch expected {
        case .state(let wanted): target = try state(wanted)
        case .rejection(.noMatchingSuccessor): target = nil
        case .evaluation(.integerOverflow(let operation, let operands)):
            target = nil
            overflow = (operation, operands)
        case .evaluation(let error): throw FormalPublicActionContract.unsupported(reference.name, error.description)
        }
        return try FormalPublicActionContract(name: reference.name, start: state(start), action: call(action),
            target: target, overflow: overflow)
    }

    /// `send` gives every distinct state one public send of the action reaches, in the model's order, and throws when
    /// the send is refused or faults. It never changes the machine.
    @_documentation(visibility: internal)
    public func _check<M: StateMachine>(make: (State) throws -> M, send: (M, Action) throws -> [M],
                                        state: (M) -> State, same: (State, State) -> Bool = (==)) -> PublicActionResult
    where State: Equatable & GeneratedModelFields {
        func describe(_ value: State) -> String {
            "\(State.self)(\(value._nativeReportFields))"
        }
        func kind(_ error: any Error) -> PublicActionVerdict.Kind {
            if case .noMatchingSuccessor = error as? GeneratedMachineError { return .noSuccessor }
            return (error as? NativeMachineEvaluationError)?.isModelEvaluationFailure == true
                ? .evaluationFailure : .unsupported
        }
        func verdict(expected: PublicActionVerdict.Kind, observed: PublicActionVerdict.Kind,
                     matches: Bool) -> PublicActionResult.Verdict {
            switch PublicActionVerdict.decide(expected: expected, observed: observed, matches: matches) {
            case .passed: .passed
            case .failed: .failed
            case .invalidStart: .invalidStart
            case .pending: preconditionFailure("Public action verdict has not been decided")
            }
        }
        let machine: M
        do { machine = try make(start) } catch {
            return .init(name: reference.name, verdict: verdict(expected: .unsupported, observed: .invalidStart, matches: false),
                detail: "Could not initialize \(describe(start)): \(error)")
        }
        let expectedKind: PublicActionVerdict.Kind
        let expectedText: String
        switch expected {
        case .state(let value):
            expectedKind = .state
            expectedText = "one of the successors to be " + describe(value)
        case .rejection(.noMatchingSuccessor(let reason)):
            expectedKind = .noSuccessor
            expectedText = String(describing: GeneratedMachineError.noMatchingSuccessor(reason: reason))
        case .evaluation(let error):
            expectedKind = kind(error)
            expectedText = error.description
        }
        func result(_ observed: String, kind: PublicActionVerdict.Kind, matches: Bool) -> PublicActionResult {
            .init(name: reference.name, verdict: verdict(expected: expectedKind, observed: kind, matches: matches),
                  detail: "One native send .\(action) from \(describe(start)); expected \(expectedText), observed \(observed)")
        }
        do {
            let successors = try send(machine, action).map(state)
            let matches: Bool = if case .state(let wanted) = expected { successors.contains { same($0, wanted) } } else { false }
            let listed = successors.map(describe).joined(separator: ", ")
            let description = successors.count == 1 ? "the successor " + listed : "the successors " + listed
            return result(description, kind: .state, matches: matches)
        } catch {
            let matches: Bool
            switch expected {
            case .rejection(.noMatchingSuccessor(let reason)):
                matches = error as? GeneratedMachineError == .noMatchingSuccessor(reason: reason)
            case .evaluation(let wanted): matches = error as? NativeMachineEvaluationError == wanted
            case .state: matches = false
            }
            return result(String(describing: error), kind: kind(error), matches: matches)
        }
    }
}

extension StateMachine {
    /// Every distinct state that one public send of `action` reaches, in the order the model gives them: the outcomes a
    /// checked step chooses among, without choosing. Throws `noMatchingSuccessor`, with the model's reasons, when the
    /// send is refused, and the evaluation error when it faults. The machine does not change.
    @_documentation(visibility: internal)
    public func _sendOutcomes(_ action: Action) throws -> [Self] {
        let refusals = RefusalReasons()
        var seen = Set<Identity>()
        var outcomes: [Self] = []
        _ = try visitOccurrences(for: action, resuming: _AuthoredCursor(resuming: nil, refusals: refusals)) { step in
            if seen.insert(step.successor.snapshot).inserted { outcomes.append(step.successor) }
            return true
        }
        guard !outcomes.isEmpty else { throw GeneratedMachineError.noMatchingSuccessor(reason: refusals.reason) }
        return outcomes
    }
}

/// A request for one public dispatch, with a state it can reach or a failure expectation.
@_documentation(visibility: internal)
public struct FormalPublicActionContract: Sendable {
    package let name: String
    package let start: TLAStateProjection
    package let action: FormalActionCall
    package let target: TLAStateProjection?
    package let overflow: (operation: NativeMachineEvaluationError.IntegerOperation, operands: [Int])?

    package static func unsupported(_ name: String, _ detail: String) -> CompilationDiagnostic {
        .init(code: .unsupportedGeneratedValueShape, stage: .rendering, path: "Expect.\(name)",
              expected: "a public action and outcome representable by the TLC interaction check",
              actual: detail, nextSafeAction: "Use checkPublicActions() for a native-only result.")
    }
}
