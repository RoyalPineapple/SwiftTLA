import SwiftSyntax
import SwiftTLA
import enum SwiftTLACheckedModel.Stmt

/// How the generated machine runs each action, and whether it can run its algorithm to the end.
/// The report is a function of the compiled program. The generated code carries none of it.
package struct MachineExecutionReport: Hashable, Sendable {
    /// How `runToCompletion(maximumSteps:)` takes a step.
    package enum RunStep: Hashable, Sendable {
        /// The run calls the author's own method on the author's struct it holds. The struct is the only holder of
        /// each collection declared with an array, set or dictionary type, so a collection write changes the
        /// collection in its own buffer. Every point at which the step can refuse or throw comes before its first
        /// write, and the step makes no choice (`InPlaceStepSyntax`).
        case authoredInPlace
        /// The run sends the action: its step can have more than one outcome, or can refuse or throw after it writes,
        /// so it runs on a copy of the state.
        case send
    }

    package struct Action: Hashable, Sendable {
        /// The action's declared name.
        package let name: String
        /// How the run takes the action's step; nil without a run, and for the action that ends the algorithm.
        package let run: RunStep?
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

extension SwiftBackend {
    /// Reports how the machine generated for `compilation` executes. Compiling the same model gives the same report.
    package static func executionReport(for compilation: MacroCompilation) -> MachineExecutionReport {
        SwiftEmitter(model: compilation).executionReport()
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
    let end: CompiledValue
    let steps: [CompiledValue: GeneratedMachineAPI.Action]
    let locations: [(value: CompiledValue, pattern: String, label: String)]
}

extension SwiftEmitter {
    func executionReport() -> MachineExecutionReport {
        let support = runToCompletionSupport()
        let actions = program.behavior.actions.map { action -> MachineExecutionReport.Action in
            var run: MachineExecutionReport.RunStep?
            if case .plan(let plan) = support, let step = plan.steps.values.first(where: { $0.compiledAction == action.id }) {
                // A step of the author's method: the run holds the struct, or sends the action.
                run = inPlaceTurn(step, plan: plan) == nil ? .send : .authoredInPlace
            }
            return .init(name: actionName(action.id), run: run)
        }
        switch support {
        case .plan: return .init(actions: actions, runToCompletion: .available)
        case .unavailable(let reason): return .init(actions: actions, runToCompletion: .unavailable(reason))
        }
    }

    private func actionName(_ id: ActionID) -> String { program[id].declaration.name }

    /// Each step must start with a test of exactly one location. The terminating
    /// step may only frame state after that test, since the runner returns there.
    private func controlEntry(of action: CompiledAction, counter: VariableID, terminal: Bool) -> CompiledValue? {
        var node = action.body
        while case .and(let first, let rest) = node {
            if terminal {
                var pending = [rest]
                while let item = pending.popLast() {
                    switch item {
                    case .unchanged: break
                    // AlgorithmLowerer seeds the conjunction of terminal writes with TRUE,
                    // including the empty conjunction of a guard-only stutter.
                    case .guard_(let guardValue) where guardValue.operation == .value(.boolean(true)): break
                    case .and(let left, let right): pending += [left, right]
                    default: return nil
                    }
                }
            }
            node = first
        }
        guard case .guard_(let entry) = node, entry.operation == .equal, entry.children.count == 2,
              entry.children[0].operation == .stateVariable(counter) else { return nil }
        switch entry.children[1].operation {
        case .controlLocation(let location): return .controlLocation(location)
        case .value(let value): return value
        default: return nil
        }
    }

    /// The legacy algorithm counter and a Swift enum guarding a complete set
    /// of methods share one dispatch plan. No case spelling determines an edge.
    func runToCompletionSupport() -> RunToCompletionSupport {
        let counters = program.layout.variables.filter { $0.declaration.origin == .programCounter }
        let counter: VariableID
        let locations: [(value: CompiledValue, pattern: String, label: String)]
        if let hidden = counters.first {
            guard counters.count == 1, program.variableTypes[hidden.id] == .controlLocation else {
                return .unavailable(.controlLocationPerProcess)
            }
            counter = hidden.id
            locations = program.layout.controlLocations.map {
                (.controlLocation($0.id), ".location\($0.id.ordinal)", $0.renderedName)
            }
        } else {
            guard authoredProcesses.isEmpty,
                  let field = program.layout.variables.first(where: { $0.declaration.name == "pc" }),
                  case .named(let type) = program.variableTypes[field.id],
                  let cases = program.enums.cases[type], !cases.isEmpty,
                  Set(cases.map(\.value)).count == cases.count else { return .unavailable(.noControlLocation) }
            counter = field.id
            locations = cases.map { ($0.value, "." + enumMember($0.name, of: type), $0.name) }
        }
        var end: CompiledValue?
        var steps: [CompiledValue: GeneratedMachineAPI.Action] = [:]
        var owners: [CompiledValue: String] = [:]
        for action in program.behavior.actions {
            let name = actionName(action.id)
            let terminal = action.isTermination
                || (counters.isEmpty && name == CompilerControlSymbol.terminatingAction.rawValue)
            let position: CompiledValue?
            if authoredProcesses.first?.plan != nil {
                // A checked turn already names its entry. Never infer one for
                // an independent input from the conditions in its body.
                if terminal {
                    position = model.finishedLocations.first.flatMap { $0 }.map { .controlLocation($0.id) }
                } else if let turn = authoredMethod(of: action.id)?.turn, let id = try? location(ofTurn: turn) {
                    position = .controlLocation(id)
                } else {
                    position = nil
                }
            } else {
                position = controlEntry(of: action, counter: counter, terminal: terminal && counters.isEmpty)
            }
            guard let location = position,
                  let entry = locations.first(where: { $0.value == location }),
                  let api = model.api.actions.first(where: { $0.compiledAction == action.id }) else {
                return .unavailable(.actionOutsideControl(name))
            }
            if let owner = owners[location] {
                return .unavailable(.sharedControlLocation(location: entry.label, actions: [owner, name]))
            }
            owners[location] = name
            guard action.bindings.isEmpty else { return .unavailable(.actionTakesPayload(name)) }
            if terminal {
                guard end == nil else { return .unavailable(.actionOutsideControl(name)) }
                end = location
            } else {
                steps[location] = api
            }
        }
        guard let end else { return .unavailable(.noTermination) }
        return .plan(.init(counter: counter, end: end, steps: steps, locations: locations))
    }

    /// `runToCompletion(maximumSteps:)`, for a program that is one sequential algorithm. A run that can hold the
    /// author's struct takes its steps on it (`authoredRunDeclarations`); any other run sends each step.
    mutating func runToCompletionDeclarations() throws -> [DeclSyntax] {
        guard case .plan(let plan) = runToCompletionSupport() else { return [] }
        if plan.steps.values.contains(where: { inPlaceTurn($0, plan: plan) != nil }) {
            return try authoredRunDeclarations(plan)
        }
        var cases: [String] = []
        for location in plan.locations {
            let label = String(reflecting: location.label)
            let pattern = "case \(location.pattern):"
            if location.value == plan.end {
                cases.append("\(pattern) return steps")
                continue
            }
            guard let action = plan.steps[location.value] else {
                cases.append("\(pattern) throw SwiftTLA.RunToCompletionError.deadlock(location: \(label))")
                continue
            }
            let admit = "try SwiftTLA._RunToCompletion.admit(steps, limit: maximumSteps, at: \(label))"
            let name = String(reflecting: action.swiftIdentifier.filter { $0 != "`" })
            cases.append("\(pattern)\n\(admit)\ntry _runStep(.\(action.swiftIdentifier), named: \(name), at: \(label))")
        }
        let source = """
        \(runToCompletionDocumentation)
        public mutating func runToCompletion(maximumSteps: \(nativeIntType)) throws -> \(nativeIntType) {
            var steps: \(nativeIntType) = 0
            while true {
                switch \(try stateValue(plan.counter, prefix: "_execution.")) {
                \(cases.joined(separator: "\n"))
                }
                steps += 1
            }
        }
        """
        return try nativeDeclarations(source) + nativeDeclarations(plan.steps.isEmpty ? "" : runStepDeclaration)
    }

    private var runToCompletionDocumentation: String {
        """
        /// Takes the algorithm's one possible step again and again until the algorithm terminates, and
        /// returns the number of steps taken. Each step is the step `send` takes, so the final state is
        /// the state that sending the same actions one at a time reaches.
        ///
        /// Throws `SwiftTLA.RunToCompletionError` when more than one step is possible, when no step is
        /// possible before the end, or when `maximumSteps` steps did not reach the end. Throws
        /// `CancellationError` when the current task, or the task whose preparation lane runs it, is cancelled;
        /// the method asks once in every `SwiftTLA._RunToCompletion.cancellationInterval` steps, starting with
        /// the first.
        /// Rethrows the evaluation error of a step, such as an arithmetic overflow.
        ///
        /// After an error the machine holds the state after its last completed step. No step is half applied.
        @discardableResult
        """
    }

    /// The step a run sends: the step `step(_:)` takes, on a copy of the state, with its errors as the run reports them.
    private var runStepDeclaration: String {
        """
        private mutating func _runStep(_ action: Action, named name: \(nativeStringType), at location: \(nativeStringType)) throws {
            do {
                try step(action)
            } catch SwiftTLA.GeneratedMachineError.noMatchingSuccessor {
                throw SwiftTLA.RunToCompletionError.deadlock(location: location)
            } catch SwiftTLA.GeneratedMachineError.ambiguousAction {
                throw SwiftTLA.RunToCompletionError.ambiguousStep(location: location, enabledActions: [name])
            }
        }
        """
    }

    /// A step of the author's method that a run takes on the author's struct it holds: the method and, for a turn of
    /// the process, the turn's number and whether it returns the `Bool` that chooses the turn after it.
    struct InPlaceTurn {
        let method: String
        let turn: (index: Int, returnsBoolean: Bool)?
    }

    /// Whether a run can hold the author's struct between its steps: every step is a call of the author's method, the
    /// machine's state is the struct's stored properties and, for a process, where the process stands.
    func authoredRunHolds(_ plan: RunToCompletionPlan) -> Bool {
        guard let authored = model.surface.authoredStruct,
              authored.processes.first?.plan?.storesFrames != true,
              plan.steps.values.allSatisfy({ authoredMethod(of: $0.compiledAction) != nil }) else { return false }
        // A process stands at a location the machine keeps outside State; a model without one keeps `pc` in State.
        let counterInState = stateMemberNames[plan.counter] != nil
        return authored.processes.isEmpty == counterInState
            && program.layout.variables.allSatisfy { stateMemberNames[$0.id] != nil || $0.id == plan.counter }
    }

    /// How the run takes `step` on the author's struct it holds, or nil when the step runs on a copy through `send`:
    /// it can refuse or throw after it writes, it makes a choice, it takes an argument, or it asks `isEnabled`.
    func inPlaceTurn(_ step: GeneratedMachineAPI.Action, plan: RunToCompletionPlan) -> InPlaceTurn? {
        guard authoredRunHolds(plan), let authored = model.surface.authoredStruct,
              let (name, labels, place) = authoredMethod(of: step.compiledAction), labels.isEmpty,
              authored.inPlaceSteps.contains(name),
              !asksEnabledness(step.compiledAction) else { return nil }
        // Only a model with one process has a run of this shape.
        guard let process = authored.processes.first else { return InPlaceTurn(method: name, turn: nil) }
        guard let index = place?.index else { return nil }
        switch process.turns[index].resultKind {
        case .unit: return InPlaceTurn(method: name, turn: (index, false))
        case .boolean: return InPlaceTurn(method: name, turn: (index, true))
        default: return nil
        }
    }

    /// `runToCompletion(maximumSteps:)` for a run that holds the author's struct, `_model`, from its first step to its
    /// end, and for a process the location it stands at, `_at`. While the run holds them, the machine's state keeps an
    /// empty value in place of each collection declared with an array, set or dictionary type, so the struct is the
    /// only holder of those buffers. A step whose every refusal and throw comes before its first write calls the
    /// author's method on `_model` (`InPlaceTurn`): it changes the collections in their own buffers, and a refusal or
    /// error leaves `_model` as it was. Any other step goes through `send`, with the state stored around it.
    /// Every way out of the run stores `_model` back.
    private mutating func authoredRunDeclarations(_ plan: RunToCompletionPlan) throws -> [DeclSyntax] {
        guard let authored = model.surface.authoredStruct else { return [] }
        let configuration = machineArguments.isEmpty ? "" : ", " + machineArguments
        let load = "_model = try Self._authoredModel(_execution\(configuration))"
        let hidden = stateMemberNames[plan.counter] == nil
        let position = try hidden ? stateValue(plan.counter, prefix: "_execution.") : ""
        func snapshot(emptying: Bool) -> String {
            let fields = model.api.variables.map { field in
                let empty = emptying ? authored.emptyValues[field.argumentLabel] : nil
                return "\(field.argumentLabel): \(empty ?? "_model.\(field.swiftIdentifier)")"
            }.joined(separator: ", ")
            return "Snapshot(state: State(\(fields))\(hidden ? ", \(variable(plan.counter)): _at" : ""))"
        }
        let store = "_execution = " + snapshot(emptying: false)
        let releases = model.api.variables.contains { authored.emptyValues[$0.argumentLabel] != nil }
        let release = releases ? "_execution = " + snapshot(emptying: true) : ""
        var usesSend = false
        var cases: [String] = []
        for location in plan.locations {
            let label = String(reflecting: location.label)
            let pattern = "case \(location.pattern):"
            if location.value == plan.end {
                cases.append("\(pattern) return steps")
                continue
            }
            guard let action = plan.steps[location.value] else {
                cases.append("\(pattern) throw SwiftTLA.RunToCompletionError.deadlock(location: \(label))")
                continue
            }
            let admit = "try SwiftTLA._RunToCompletion.admit(steps, limit: maximumSteps, at: \(label))"
            guard let step = inPlaceTurn(action, plan: plan) else {
                usesSend = true
                let name = String(reflecting: action.swiftIdentifier.filter { $0 != "`" })
                let lines = [admit, store, "try _runStep(.\(action.swiftIdentifier), named: \(name), at: \(label))", load,
                    hidden ? "_at = \(position)" : "", release]
                cases.append(([pattern] + lines.filter { !$0.isEmpty }).joined(separator: "\n"))
                continue
            }
            let call = "_model.`\(step.method)`()"
            guard let turn = step.turn else {
                cases.append("""
                \(pattern)
                    \(admit)
                    try SwiftTLA._RunToCompletion.takeInPlace(at: \(label)) { try SwiftTLA._authoredStep(\(call)) }
                """)
                continue
            }
            guard let process = authored.processes.first, let checked = process.plan, checked.turns.indices.contains(turn.index)
            else { throw unsupported("an in-place process turn without a checked plan") }
            // A turn that asserts has its call written by `authoredTurnCall`, which asks the copy first.
            guard !turnAsserts(.init(process: 0, index: turn.index)) else { throw unsupported("an in-place process turn that asserts") }
            let paths = checked.turns[turn.index]
            func destination(_ statements: [Stmt]?) throws -> String {
                guard let statements, statements.count == 1, case .assign(let field, let value, _) = statements[0],
                      field == process.position else { throw unsupported("an in-place step without one destination") }
                return try checkedDestination(value, process: 0)
            }
            // Both the in-place and ordinary step use the compiler-resolved destinations. Assigning the location cannot
            // fail after the authored step writes.
            let take: String
            if turn.returnsBoolean {
                take = """
                var _turn = false
                try SwiftTLA._RunToCompletion.takeInPlace(at: \(label)) { _turn = try SwiftTLA._authoredResult(\(call)) }
                _at = _turn ? \(try destination(paths.completed)) : \(try destination(paths.otherwise))
                """
            } else {
                take = """
                try SwiftTLA._RunToCompletion.takeInPlace(at: \(label)) { try SwiftTLA._authoredStep(\(call)) }
                _at = \(try destination(paths.completed))
                """
            }
            cases.append("""
            \(pattern)
                \(admit)
                \(take)
                _model._swiftTLAPosition = Self._authoredPosition(_at)
            """)
        }
        let setup = ["var _model = try Self._authoredModel(_execution\(configuration))", hidden ? "var _at = \(position)" : "",
            release, "defer { \(store) }"].filter { !$0.isEmpty }
        let counter = model.api.variables.first { $0.id == plan.counter }
        let selector = hidden ? "_at" : "_model.\(counter?.swiftIdentifier ?? variable(plan.counter))"
        let source = """
        \(runToCompletionDocumentation)
        public mutating func runToCompletion(maximumSteps: \(nativeIntType)) throws -> \(nativeIntType) {
            \(setup.joined(separator: "\n"))
            var steps: \(nativeIntType) = 0
            while true {
                switch \(selector) {
                \(cases.joined(separator: "\n"))
                }
                steps += 1
            }
        }
        """
        return try nativeDeclarations(source) + nativeDeclarations(usesSend ? runStepDeclaration : "")
    }
}
