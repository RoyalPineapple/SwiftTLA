import SwiftSyntax
import SwiftTLA
import SwiftTLACheckedModel

/// The step the algorithm takes at each place it can stand: each case of the process's `Position`, or of the `pc` enum
/// of a model that keeps one in State.
struct RunToCompletionPlan {
    /// The field that says where the algorithm stands.
    let counter: FieldID
    /// The case of the place where the algorithm has ended.
    let end: Int
    /// The action taken at each case.
    let steps: [Int: GeneratedMachineAPI.Action]
    /// Each case, with its pattern and the label errors name it by.
    let locations: [(index: Int, pattern: String, label: String)]
}

extension SwiftEmitter {
    /// The case of `pc` that `action` starts at: its first statement is `try #when(pc == .place)`. The action that ends
    /// the algorithm is that test alone.
    private func controlEntry(of action: SwiftTLACheckedModel.Model.Action, counter: FieldID, terminal: Bool) -> Int? {
        guard case .when(let test, _)? = action.body.first, !terminal || action.body.count == 1,
              case .apply(.equal, let operands) = test.kind, operands.count == 2,
              case .field(let field) = operands[0].kind, field == counter,
              case .enumCase(let index, let payload) = operands[1].kind, payload.isEmpty else { return nil }
        return index
    }

    /// The plan of a run to the end, when the model is one sequential algorithm: one process, or a `pc` enum in State whose
    /// every action starts by testing it, with one next step at each place and one action that ends it. `nil` otherwise.
    func runToCompletionPlan() -> RunToCompletionPlan? {
        let counter: FieldID
        let locations: [(index: Int, pattern: String, label: String)]
        var entries: [GeneratedMachineAPI.Action.Step: Int] = [:]
        var end: Int?
        func pattern(_ name: String) -> String { ".`\(Name.unescaped(name))`" }
        if let process = authoredProcesses.first {
            guard authoredProcesses.count == 1, process.family == nil else { return nil }
            guard let position = self.counter(of: 0) else { return nil }
            counter = position
            let cases = process.positions.cases
            locations = cases.indices.map { ($0, pattern(cases[$0].name), cases[$0].text) }
            // A checked turn names its own case. Never infer one for an independent input from its body.
            for (index, turn) in model.processTurnActions[0].enumerated() { entries[turn.step] = index }
            for action in model.api.actions where action.isTermination {
                entries[action.step] = cases.count - 1
                end = end == nil ? cases.count - 1 : -1
            }
        } else {
            guard let index = checked.fields.firstIndex(where: { $0.storage == .state && $0.name.unescapedSwift == "pc" }),
                  case .enumeration(let type) = checked.fields[index].type, !type.cases.isEmpty,
                  type.cases.allSatisfy({ $0.fields.isEmpty }), Set(type.cases.map(\.text)).count == type.cases.count,
                  let field = model.api.variables.first(where: { $0.argumentLabel == "pc" }) else {
                return nil
            }
            counter = field.id
            locations = type.cases.indices.map { ($0, pattern(type.cases[$0].name), Name.unescaped(type.cases[$0].name)) }
            for action in checked.actions {
                let method = Name.unescaped(action.name.swift)
                let terminal = method == CompilerControlSymbol.terminatingAction.rawValue
                guard let api = model.api.actions.first(where: { authoredMethod(of: $0.step)?.name == method }) else {
                    continue
                }
                guard let entry = controlEntry(of: action, counter: FieldID(index), terminal: terminal) else {
                    return nil
                }
                entries[api.step] = entry
                if terminal { end = end == nil ? entry : -1 }
            }
        }
        var steps: [Int: GeneratedMachineAPI.Action] = [:]
        var owners: [Int: String] = [:]
        for api in model.api.actions {
            let name = api.name
            guard let location = entries[api.step], let entry = locations.first(where: { $0.index == location }) else {
                return nil
            }
            if let owner = owners[location] {
                return nil
            }
            owners[location] = name
            guard api.bindings.isEmpty else { return nil }
            if location != end { steps[location] = api }
        }
        guard let end else { return nil }
        guard end >= 0 else { return nil }
        return .init(counter: counter, end: end, steps: steps, locations: locations)
    }

    /// `runToCompletion(maximumSteps:)`, for a program that is one sequential algorithm. A run that can hold the
    /// author's struct takes its steps on it (`authoredRunDeclarations`); any other run sends each step.
    mutating func runToCompletionDeclarations() throws -> [DeclSyntax] {
        guard let plan = runToCompletionPlan() else { return [] }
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
            cases.append("\(pattern)\n\(admit)\ntry _runStep(.\(action.swiftIdentifier), at: \(label))")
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
        private mutating func _runStep(_ action: Action, at location: \(nativeStringType)) throws {
            do {
                try step(action)
            } catch SwiftTLA.GeneratedMachineError.noMatchingSuccessor {
                throw SwiftTLA.RunToCompletionError.deadlock(location: location)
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
              plan.steps.values.allSatisfy({ authoredMethod(of: $0.step) != nil }) else { return false }
        // A process stands at a location the machine keeps outside State; a model without one keeps `pc` in State.
        let counterInState = stateMemberNames[plan.counter] != nil
        return authored.processes.isEmpty == counterInState
            && hiddenFields.allSatisfy { $0 == .process(plan.counter) }
    }

    /// How the run takes `step` on the author's struct it holds, or nil when the step runs on a copy through `send`:
    /// it can refuse or throw after it writes, it makes a choice, it takes an argument, or it asks `isEnabled`.
    func inPlaceTurn(_ step: GeneratedMachineAPI.Action, plan: RunToCompletionPlan) -> InPlaceTurn? {
        guard authoredRunHolds(plan), let authored = model.surface.authoredStruct,
              let (name, labels, place) = authoredMethod(of: step.step), labels.isEmpty,
              authored.inPlaceSteps.contains(name) || authored.pickingSteps.contains(name),
              !asksEnabledness(step) else { return nil }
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
                let lines = [admit, store, "try _runStep(.\(action.swiftIdentifier), at: \(label))", load,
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
            var saved: [HiddenField: String] = [:]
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
