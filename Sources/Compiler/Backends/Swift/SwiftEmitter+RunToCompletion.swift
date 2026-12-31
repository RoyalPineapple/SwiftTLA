import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel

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

/// The step the algorithm takes at each place it can stand: each case of the process's `Position`, or of the `pc` enum
/// of a model that keeps one in State.
struct RunToCompletionPlan {
    /// The field that says where the algorithm stands.
    let counter: VariableID
    /// The case of the place where the algorithm has ended.
    let end: Int
    /// The action taken at each case.
    let steps: [Int: GeneratedMachineAPI.Action]
    /// Each case, with its pattern and the label errors name it by.
    let locations: [(index: Int, pattern: String, label: String)]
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

    private func actionName(_ id: SwiftTLA.ActionID) -> String { program[id].declaration.name }

    /// The case of `pc` that `action` starts at: its first statement is `try #when(pc == .place)`. The action that ends
    /// the algorithm is that test alone.
    private func controlEntry(of action: SwiftTLACheckedModel.Model.Action, counter: FieldID, terminal: Bool) -> Int? {
        guard case .when(let test, _)? = action.body.first, !terminal || action.body.count == 1,
              case .apply(.equal, let operands) = test.kind, operands.count == 2,
              case .field(let field) = operands[0].kind, field == counter,
              case .enumCase(let index, let payload) = operands[1].kind, payload.isEmpty else { return nil }
        return index
    }

    /// One process, or a `pc` enum in State whose every action starts by testing it, has one next step at each place.
    func runToCompletionSupport() -> RunToCompletionSupport {
        let counter: VariableID
        let locations: [(index: Int, pattern: String, label: String)]
        var entries: [SwiftTLA.ActionID: Int] = [:]
        var end: Int?
        func pattern(_ name: String) -> String { ".`\(Name.unescaped(name))`" }
        if let process = authoredProcesses.first {
            guard authoredProcesses.count == 1, process.family == nil else { return .unavailable(.controlLocationPerProcess) }
            guard let position = self.counter(of: 0) else { return .unavailable(.noControlLocation) }
            counter = position.id
            let cases = process.positions.cases
            locations = cases.indices.map { ($0, pattern(cases[$0].name), cases[$0].text) }
            // A checked turn names its own case. Never infer one for an independent input from its body.
            for (index, turn) in model.processTurnActions[0].enumerated() { entries[turn.compiledAction] = index }
            for action in model.api.actions where program[action.compiledAction].isTermination {
                entries[action.compiledAction] = cases.count - 1
                end = end == nil ? cases.count - 1 : -1
            }
        } else {
            guard let index = checked.fields.firstIndex(where: { $0.storage == .state && $0.name.unescapedSwift == "pc" }),
                  case .enumeration(let type) = checked.fields[index].type, !type.cases.isEmpty,
                  type.cases.allSatisfy({ $0.fields.isEmpty }), Set(type.cases.map(\.text)).count == type.cases.count,
                  let field = model.api.variables.first(where: { $0.argumentLabel == "pc" }) else {
                return .unavailable(.noControlLocation)
            }
            counter = field.id
            locations = type.cases.indices.map { ($0, pattern(type.cases[$0].name), Name.unescaped(type.cases[$0].name)) }
            for action in checked.actions {
                let method = Name.unescaped(action.name.swift)
                let terminal = method == CompilerControlSymbol.terminatingAction.rawValue
                guard let api = model.api.actions.first(where: { authoredMethod(of: $0.compiledAction)?.name == method }) else {
                    continue
                }
                guard let entry = controlEntry(of: action, counter: FieldID(index), terminal: terminal) else {
                    return .unavailable(.actionOutsideControl(actionName(api.compiledAction)))
                }
                entries[api.compiledAction] = entry
                if terminal { end = end == nil ? entry : -1 }
            }
        }
        var steps: [Int: GeneratedMachineAPI.Action] = [:]
        var owners: [Int: String] = [:]
        for api in model.api.actions {
            let name = actionName(api.compiledAction)
            guard let location = entries[api.compiledAction], let entry = locations.first(where: { $0.index == location }) else {
                return .unavailable(.actionOutsideControl(name))
            }
            if let owner = owners[location] {
                return .unavailable(.sharedControlLocation(location: entry.label, actions: [owner, name]))
            }
            owners[location] = name
            guard program[api.compiledAction].bindings.isEmpty else { return .unavailable(.actionTakesPayload(name)) }
            if location != end { steps[location] = api }
        }
        guard let end else { return .unavailable(.noTermination) }
        guard end >= 0 else { return .unavailable(.actionOutsideControl(CompilerControlSymbol.terminatingAction.rawValue)) }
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
            if location.index == plan.end {
                cases.append("\(pattern) return steps")
                continue
            }
            guard let action = plan.steps[location.index] else {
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
                switch \(try stateValue(plan.counter, prefix: "self.")) {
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
        /// Takes the algorithm's next step again and again until the algorithm terminates, and returns the
        /// number of steps taken. Each step is the step `step(_:)` takes: a `#oneOf` with several values
        /// takes one at random.
        ///
        /// Throws `SwiftTLA.RunToCompletionError` when no step is possible before the end, or when
        /// `maximumSteps` steps did not reach the end. Throws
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

    /// A standalone run can mutate in place when the gate proved every refusal
    /// and choice precedes the first write.
    struct InPlaceTurn {
        let method: String
        let turn: MacroCompilation.ProcessTurn?
        let picks: Bool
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
              authored.inPlaceSteps.contains(name) || authored.pickingSteps.contains(name),
              !asksEnabledness(step.compiledAction) else { return nil }
        let picks = !authored.inPlaceSteps.contains(name)
        if let process = authored.processes.first {
            guard let place, place.process == 0 else { return nil }
            switch process.turns[place.index].resultKind {
            case .unit, .boolean: break
            default: return nil
            }
        }
        return InPlaceTurn(method: name, turn: place, picks: picks)
    }

    /// `runToCompletion(maximumSteps:)` for a run that holds the author's struct, `_model`, from its first step to its
    /// end, and for a process the location it stands at, `_at`. While the run holds them, the machine's state keeps an
    /// empty value in place of each collection declared with an array, set or dictionary type, so the struct is the
    /// only holder of those buffers. A step whose every refusal and throw comes before its first write calls the
    /// author's method on `_model` (`InPlaceTurn`): it changes the collections in their own buffers, and a refusal or
    /// error leaves `_model` as it was. Any other step goes through `send`, with the state stored around it.
    /// Every way out of the run stores `_model` back.
    private mutating func authoredRunDeclarations(_ plan: RunToCompletionPlan) throws -> [DeclSyntax] {
        guard model.surface.authoredStruct != nil else { return [] }
        let load = "_model = self"
        let hidden = stateMemberNames[plan.counter] == nil
        let position = try hidden ? stateValue(plan.counter, prefix: "self.") : ""
        let store = "self = " + bindingControls("_model", hidden ? ", \(variable(plan.counter)): _at" : "")
        let release = String(releaseBuffers.dropLast())
        var usesSend = false
        var cases: [String] = []
        for location in plan.locations {
            let label = String(reflecting: location.label)
            let pattern = "case \(location.pattern):"
            if location.index == plan.end {
                cases.append("\(pattern) return steps")
                continue
            }
            guard let action = plan.steps[location.index] else {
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
            let choices = step.picks ? "_choices" : "nil"
            func selected(_ call: String) -> String {
                step.picks ? "try SwiftTLA._pickInPlace(choices: nil) { _choices in \(call) }" : call
            }
            guard let place = step.turn else {
                let arguments = Self.attemptArguments([], choices: choices, assertions: "nil")
                let take = selected("try SwiftTLA._authoredStep(_model.`\(step.method)`(\(arguments)))")
                cases.append("""
                \(pattern)
                    \(admit)
                    try SwiftTLA._RunToCompletion.takeInPlace(at: \(label)) { \(take) }
                """)
                continue
            }
            guard let checked = authoredProcesses[place.process].plan else {
                throw unsupported("an in-place process turn without a checked plan")
            }
            var saved: [VariableID: String] = [:]
            let turn = try checkedTurn(checked.turns[place.index], process: place.process, binding: nil,
                here: place.index, on: "_model", storage: [:], services: "nil",
                choices: choices, assertions: "nil", kept: &saved)
            guard saved.isEmpty else { throw unsupported("a standalone in-place turn with suspended locals") }
            let call = selected(turn.call)
            cases.append("""
            \(pattern)
                \(admit)
                \(turn.entry)
                try SwiftTLA._RunToCompletion.takeInPlace(at: \(label)) { \(call) }
                \(turn.destination)
                _at = _to
                _model._swiftTLAPosition = _at
            """)
        }
        let setup = ["var _model = self", hidden ? "var _at = \(position)" : "",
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
