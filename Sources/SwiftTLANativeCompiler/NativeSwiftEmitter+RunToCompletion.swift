import SwiftSyntax
import SwiftTLA

/// How the generated machine runs each action, and whether it can run its algorithm to the end.
/// The report is a function of the compiled program. The generated code carries none of it.
package struct MachineExecutionReport: Hashable, Sendable {
    package enum StepPath: Hashable, Sendable {
        /// One straight line of steps whose collection writes change the collection in its own buffer.
        case inPlace
        /// One straight line of steps that builds the next state as a value. With `commitsInPlace`, the line has
        /// one outcome at most and `send` assigns it to the machine's own state, without collecting successors.
        case straightLine(commitsInPlace: Bool)
        /// A tree of outcomes, for the given reason.
        case tree(TreeStepReason)
    }

    package struct Action: Hashable, Sendable {
        /// The action's declared name.
        package let name: String
        package let path: StepPath
        /// The arguments whose check on `send` builds the whole domain before it looks for the value, because
        /// the domain holds an integer range in a shape the check cannot decide from the value alone.
        /// Such a check takes time and memory in proportion to the range.
        package let argumentChecksEnumeratingDomain: [String]
    }

    package enum RunToCompletion: Hashable, Sendable {
        case available
        case unavailable(Unavailable)
    }

    /// Why the machine has no `runToCompletion(maximumSteps:)`.
    package enum Unavailable: Hashable, Sendable {
        /// The program has no control location, so it has no end to run to.
        case noControlLocation
        /// The program has one control location for each process. The processes interleave, so no single next step exists.
        case controlLocationPerProcess
        /// The program has no terminating action, so no control location marks its end.
        case noTermination
        /// The named action does not begin with a guard on the control location.
        case actionOutsideControl(String)
        /// The named action takes a payload that only a caller can choose.
        case actionTakesPayload(String)
        /// The named actions start at the same control location.
        case sharedControlLocation(location: String, actions: [String])
    }

    /// One entry for each action, in declaration order.
    package let actions: [Action]
    package let runToCompletion: RunToCompletion
}

extension SwiftNativeCompiler {
    /// Reports how the machine generated for `compilation` executes. Compiling the same model gives the same report.
    package static func executionReport(for compilation: MacroCompilation) -> MachineExecutionReport {
        NativeSwiftEmitter(model: compilation).executionReport()
    }
}

enum RunToCompletionSupport {
    case plan(RunToCompletionPlan)
    case unavailable(MachineExecutionReport.Unavailable)
}

/// The step the algorithm takes at each control location.
struct RunToCompletionPlan {
    let counter: VariableID
    /// The location of the terminating action.
    let end: ControlLocationID
    let steps: [ControlLocationID: GeneratedMachineAPI.Action]
}

extension NativeSwiftEmitter {
    func executionReport() -> MachineExecutionReport {
        let actions = program.behavior.actions.map { action -> MachineExecutionReport.Action in
            let path: MachineExecutionReport.StepPath
            switch stepPath(for: action) {
            case .inPlace: path = .inPlace
            case .straightLine(_, let commits): path = .straightLine(commitsInPlace: commits)
            case .tree(let reason): path = .tree(reason)
            }
            let enumerated = action.bindings.filter(argumentCheckEnumeratesDomain).map(\.sourceName)
            return .init(name: actionName(action.id), path: path, argumentChecksEnumeratingDomain: enumerated)
        }
        switch runToCompletionSupport() {
        case .plan: return .init(actions: actions, runToCompletion: .available)
        case .unavailable(let reason): return .init(actions: actions, runToCompletion: .unavailable(reason))
        }
    }

    private func actionName(_ id: ActionID) -> String { program.layout.actions[id.ordinal].declaration.name }

    /// The control location an action is guarded on: the first conjunct of its body, `counter == location`.
    private func controlEntry(of action: CompiledAction, counter: VariableID) -> ControlLocationID? {
        var node = action.body
        while case .and(let first, _) = node { node = first }
        guard case .guard_(let entry) = node, entry.operation == .equal, entry.children.count == 2,
              entry.children[0].operation == .stateVariable(counter) else { return nil }
        switch entry.children[1].operation {
        case .controlLocation(let location), .value(.controlLocation(let location)): return location
        default: return nil
        }
    }

    /// Every action is disabled away from its own control location, so the action in the plan is
    /// the only one that can step there.
    func runToCompletionSupport() -> RunToCompletionSupport {
        let counters = program.layout.variables.filter { $0.declaration.origin == .programCounter }
        guard let counter = counters.first?.id else { return .unavailable(.noControlLocation) }
        guard counters.count == 1, program.variableTypes[counter] == .controlLocation else {
            return .unavailable(.controlLocationPerProcess)
        }
        var end: ControlLocationID?
        var steps: [ControlLocationID: GeneratedMachineAPI.Action] = [:]
        var owners: [ControlLocationID: String] = [:]
        for action in program.behavior.actions {
            let name = actionName(action.id)
            guard let location = controlEntry(of: action, counter: counter),
                  let api = model.api.actions.first(where: { $0.compiledAction == action.id }) else {
                return .unavailable(.actionOutsideControl(name))
            }
            if let owner = owners[location] {
                let label = program.layout.controlLocations.first { $0.id == location }?.renderedName ?? ""
                return .unavailable(.sharedControlLocation(location: label, actions: [owner, name]))
            }
            owners[location] = name
            if program.layout.actions[action.id.ordinal].isTermination {
                end = location
            } else {
                guard action.bindings.isEmpty else { return .unavailable(.actionTakesPayload(name)) }
                steps[location] = api
            }
        }
        guard let end else { return .unavailable(.noTermination) }
        return .plan(.init(counter: counter, end: end, steps: steps))
    }

    /// `runToCompletion(maximumSteps:)`, for a program that is one sequential algorithm.
    /// A step that has a commit function runs it directly. It is the function `send` runs for the same action.
    func runToCompletionDeclarations() throws -> [DeclSyntax] {
        guard case .plan(let plan) = runToCompletionSupport() else { return [] }
        var usesSend = false
        let configurationArguments = machineArguments.isEmpty ? "" : ", " + machineArguments
        func commits(_ action: CompiledAction) -> Bool {
            switch stepPath(for: action) {
            case .inPlace: true
            case .straightLine(_, let commits): commits
            case .tree: false
            }
        }
        let cases = program.layout.controlLocations.map { location -> String in
            let label = String(reflecting: location.renderedName)
            let pattern = "case .location\(location.id.ordinal):"
            if location.id == plan.end { return "\(pattern) return steps" }
            guard let action = plan.steps[location.id] else {
                return "\(pattern) throw SwiftTLA.RunToCompletionError.deadlock(location: \(label))"
            }
            let admit = "try SwiftTLA._RunToCompletion.admit(steps, limit: maximumSteps, at: \(label))"
            if commits(program[action.compiledAction]) {
                return """
                \(pattern)
                    \(admit)
                    guard try Self._commit\(action.compiledAction.ordinal)(&_execution\(configurationArguments)) else {
                        throw SwiftTLA.RunToCompletionError.deadlock(location: \(label))
                    }
                """
            }
            usesSend = true
            let name = String(reflecting: action.swiftIdentifier.filter { $0 != "`" })
            return """
            \(pattern)
                \(admit)
                try _runStep(.\(action.swiftIdentifier), named: \(name), at: \(label))
            """
        }
        let runStep = usesSend ? """
        private mutating func _runStep(_ action: Action, named name: \(nativeStringType), at location: \(nativeStringType)) throws {
            do {
                try send(action)
            } catch SwiftTLA.GeneratedMachineError.noMatchingSuccessor {
                throw SwiftTLA.RunToCompletionError.deadlock(location: location)
            } catch SwiftTLA.GeneratedMachineError.ambiguousAction {
                throw SwiftTLA.RunToCompletionError.ambiguousStep(location: location, enabledActions: [name])
            }
        }
        """ : ""
        return try nativeDeclarations("""
        /// Takes the algorithm's one possible step again and again until the algorithm terminates, and
        /// returns the number of steps taken. Each step is the step `send` takes, so the final state is
        /// the state that sending the same actions one at a time reaches.
        ///
        /// Throws `SwiftTLA.RunToCompletionError` when more than one step is possible, when no step is
        /// possible before the end, or when `maximumSteps` steps did not reach the end. Throws
        /// `CancellationError` when the current task is cancelled; the method reads the task's flag once
        /// in every `SwiftTLA._RunToCompletion.cancellationInterval` steps, starting with the first.
        /// Rethrows the evaluation error of a step, such as an arithmetic overflow.
        ///
        /// After an error the machine holds the state after its last completed step. No step is half applied.
        @discardableResult
        public mutating func runToCompletion(maximumSteps: \(nativeIntType)) throws -> \(nativeIntType) {
            var steps: \(nativeIntType) = 0
            while true {
                switch _execution.\(variable(plan.counter)) {
                \(cases.joined(separator: "\n"))
                }
                steps += 1
            }
        }
        \(runStep)
        """)
    }
}
