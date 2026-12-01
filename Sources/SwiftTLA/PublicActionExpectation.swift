/// A validation can select an exploration property or one public action.
public enum ValidationCheckReference: Sendable {
    case property(PropertyReference)
    case publicAction(PropertyReference)
}

public protocol ValidationCheck: Sendable {
    var validationCheckReference: ValidationCheckReference { get }
}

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

public protocol PublicActionDeclaration: SpecComponent, ValidationCheck {
    var reference: PropertyReference { get }
}

extension PublicActionDeclaration {
    public var validationCheckReference: ValidationCheckReference { .publicAction(reference) }
}

// The syntax parser retains selection identity. Swift checks and constructs the actual operands.
package struct ParsedPublicAction: PublicActionDeclaration {
    package let reference: PropertyReference
    package init(name: String) { reference = PropertyReference(name: name) }
}

/// The generated model supplies its own State and Action as the generic arguments.
public struct PublicActionExpectation<State: Hashable & Sendable, Action: Sendable>: PublicActionDeclaration {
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
                                         state: (M) -> State) -> PublicActionResult {
        var machine: M
        do { machine = try make(start) } catch {
            return .init(name: reference.name, verdict: .invalidStart, detail: "Could not initialize \(start): \(error)")
        }
        let before = machine.snapshot
        let expectedText: String
        switch expected {
        case .state(let value): expectedText = String(describing: value)
        case .rejection(let error): expectedText = String(describing: error)
        case .evaluation(let error): expectedText = error.description
        }
        func result(_ passed: Bool, _ observed: String) -> PublicActionResult {
            .init(name: reference.name, verdict: passed ? .passed : .failed,
                  detail: "One native send .\(action) from \(start); expected \(expectedText), observed \(observed)")
        }
        do {
            try send(&machine, action)
            let after = state(machine)
            if case .state(let wanted) = expected { return result(after == wanted, String(describing: after)) }
            return result(false, "success with \(after)")
        } catch {
            let matches: Bool
            switch expected {
            case .rejection(let wanted):
                matches = (wanted == .noMatchingSuccessor || wanted == .ambiguousAction) && error as? GeneratedMachineError == wanted
            case .evaluation(let wanted): matches = wanted.isModelEvaluationFailure && error as? NativeMachineEvaluationError == wanted
            case .state: matches = false
            }
            let unchanged = machine.snapshot == before
            return result(matches && unchanged, "\(error) (\(unchanged ? "snapshot preserved" : "snapshot changed"))")
        }
    }
}

extension TLASpec {
    package mutating func register(publicAction: any PublicActionDeclaration) {
        publicActionDeclarations.append((publicAction.reference, publicAction))
    }

    /// Bind the generated scenario to the declarations selected by the authored builder.
    @_documentation(visibility: internal)
    public func _publicActions<S, A>(for scenario: String, names: [String],
                                     as type: PublicActionExpectation<S, A>.Type) throws -> [PublicActionExpectation<S, A>] {
        guard let selection = validationScenarios.first(where: { $0.name == scenario })?.publicActionSelections,
              selection.map(\.name) == names else { throw ExplorationError.configurationMismatch }
        return try selection.map { id in
            guard let action = publicActionDeclarations.first(where: { $0.reference == id })?.declaration as? PublicActionExpectation<S, A>
            else { throw ExplorationError.configurationMismatch }
            return action
        }
    }
}

/// A request for exactly one public dispatch, with a successful target or a failure expectation.
@_documentation(visibility: internal)
public struct FormalPublicActionContract: Sendable {
    let name: String
    let start: TLAStateProjection
    let action: FormalActionCall
    let target: TLAStateProjection?
    let overflow: (operation: NativeMachineEvaluationError.IntegerOperation, operands: [Int])?

    static func unsupported(_ name: String, _ detail: String) -> CompilationDiagnostic {
        .init(code: .unsupportedGeneratedValueShape, stage: .rendering, path: "Expect.\(name)",
              expected: "a public action and outcome representable by the TLC interaction check",
              actual: detail, nextSafeAction: "Use checkPublicActions() for a native-only result.")
    }
}

public struct RenderedPublicActionCheck: Sendable {
    public let name: String
    public let bundle: TLAModuleBundle
    public let invariant: String
    public let postcondition: String
}
