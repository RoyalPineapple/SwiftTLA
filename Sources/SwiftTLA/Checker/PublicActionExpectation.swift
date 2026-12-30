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
    private enum Outcome: Sendable {
        case state(State)
        case rejection(GeneratedMachineError)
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

    public init(_ name: String = "", sending action: Action, from start: State, toProduce state: State) {
        self.init(name, action, start, .state(state))
    }

    public init(_ name: String = "", sending action: Action, from start: State, toFailWith error: GeneratedMachineError) {
        self.init(name, action, start, .rejection(error))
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
            $0._check(make: make, send: { try $0._step($1) }, state: { $0 }, same: State._sameFields)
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
        case .rejection(let error): throw FormalPublicActionContract.unsupported(reference.name, "\(error)")
        case .evaluation(.integerOverflow(let operation, let operands)):
            target = nil
            overflow = (operation, operands)
        case .evaluation(let error): throw FormalPublicActionContract.unsupported(reference.name, error.description)
        }
        return try FormalPublicActionContract(name: reference.name, start: state(start), action: call(action),
            target: target, overflow: overflow)
    }

    @_documentation(visibility: internal)
    public func _check<M: StateMachine>(make: (State) throws -> M, send: (inout M, Action) throws -> Void,
                                        state: (M) -> State, same: (State, State) -> Bool = (==)) -> PublicActionResult
    where State: Equatable & GeneratedModelFields {
        func describe(_ value: State) -> String {
            "\(State.self)(\(value._nativeReportFields))"
        }
        func kind(_ error: any Error) -> PublicActionVerdict.Kind {
            switch error as? GeneratedMachineError {
            case .noMatchingSuccessor: return .noSuccessor
            case .ambiguousAction: return .ambiguous
            default:
                return (error as? NativeMachineEvaluationError)?.isModelEvaluationFailure == true
                    ? .evaluationFailure : .unsupported
            }
        }
        func verdict(expected: PublicActionVerdict.Kind, observed: PublicActionVerdict.Kind, matches: Bool,
                     unchanged: Bool) -> PublicActionResult.Verdict {
            switch PublicActionVerdict.decide(expected: expected, observed: observed, matches: matches, unchanged: unchanged) {
            case .passed: .passed
            case .failed: .failed
            case .invalidStart: .invalidStart
            case .pending: preconditionFailure("Public action verdict has not been decided")
            }
        }
        var machine: M
        do { machine = try make(start) } catch {
            return .init(name: reference.name,
                verdict: verdict(expected: .unsupported, observed: .invalidStart, matches: false, unchanged: true),
                detail: "Could not initialize \(describe(start)): \(error)")
        }
        let before = machine.snapshot
        let expectedKind: PublicActionVerdict.Kind
        let expectedText: String
        switch expected {
        case .state(let value):
            expectedKind = .state
            expectedText = describe(value)
        case .rejection(let error):
            expectedKind = kind(error)
            expectedText = String(describing: error)
        case .evaluation(let error):
            expectedKind = kind(error)
            expectedText = error.description
        }
        func result(_ observed: String, kind: PublicActionVerdict.Kind, matches: Bool, unchanged: Bool) -> PublicActionResult {
            .init(name: reference.name, verdict: verdict(expected: expectedKind, observed: kind, matches: matches, unchanged: unchanged),
                  detail: "One native send .\(action) from \(describe(start)); expected \(expectedText), observed \(observed)")
        }
        do {
            try send(&machine, action)
            let after = state(machine)
            let matches: Bool = if case .state(let wanted) = expected { same(after, wanted) } else { false }
            let description = expectedKind == .state ? describe(after) : "success with \(describe(after))"
            return result(description, kind: .state, matches: matches, unchanged: false)
        } catch {
            let matches: Bool
            switch expected {
            case .rejection(let wanted): matches = error as? GeneratedMachineError == wanted
            case .evaluation(let wanted): matches = error as? NativeMachineEvaluationError == wanted
            case .state: matches = false
            }
            let unchanged = machine.snapshot == before
            return result("\(error) (\(unchanged ? "snapshot preserved" : "snapshot changed"))", kind: kind(error),
                matches: matches, unchanged: unchanged)
        }
    }
}

/// A request for exactly one public dispatch, with a successful target or a failure expectation.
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
