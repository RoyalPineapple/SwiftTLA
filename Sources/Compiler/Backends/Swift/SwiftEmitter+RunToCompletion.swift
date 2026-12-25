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

    /// A step of the author's method that a run takes on the author's struct it holds: the method and, for a turn of
    /// the process, the turn's number and whether it returns the `Bool` that chooses the turn after it.
    struct InPlaceTurn {
        /// How a turn that may return to where it stood tells a stutter, no step, from a step: a method that changes
        /// nothing needs no test, one that writes compares the fields it writes with their values before.
        enum Stutter {
            case still
            case compare([String])
        }

        let method: String
        let turn: (index: Int, returnsBoolean: Bool)?
        /// The method's arguments, read from the kept values the struct stores (`keptArguments`).
        var arguments = ""
        /// The kept value the struct stores the method's result in, for a turn whose result the process keeps.
        var keeps: String?
        /// For a request in a `do` whose `catch` reads the error: the kept value the error goes to, and the Swift tuple
        /// the method gives, `(replied, reply, error)` or `(replied, error)` for a request with no reply.
        var catches: (property: String, tuple: String)?
        /// The step makes a choice: it runs through `_pickInPlace`, which tries the next value when a run is refused.
        var picks = false
        /// The turn returns `Progress<Void>`: `.pending` leaves the process where it stands, waiting.
        var pends = false
        /// The turn returns `Bool?`: `nil` takes the third way out (`absent`).
        var optional = false
        /// Set for a member's turn that may return to where it stood: the turn answers `false`, not taken, when it
        /// stuttered, so a run counts only its steps.
        var stutter: Stutter?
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
        // A step that makes a choice picks through `_pickInPlace` (`inPlaceTake`).
        let picks = !authored.inPlaceSteps.contains(name)
        // Only a model with one process has a run of this shape.
        guard let process = authored.processes.first else { return InPlaceTurn(method: name, turn: nil, picks: picks) }
        guard let index = place?.index else { return nil }
        switch process.turns[index].resultKind {
        case .unit: return InPlaceTurn(method: name, turn: (index, false), picks: picks)
        case .boolean: return InPlaceTurn(method: name, turn: (index, true), picks: picks)
        default: return nil
        }
    }

    /// The code that takes process turn `turn` on `_model` and moves `_at` to where the process goes next. `run` wraps the
    /// call of the author's method, `_model.method()`, in the statement that takes it. Both the in-place and the
    /// ordinary step use the compiler-resolved destinations: assigning the location cannot fail after the method writes.
    ///
    /// A turn that picks moves `_at` inside `_pickInPlace`, and a pick that stuttered (`stutter`) is refused there.
    func inPlaceTake(_ step: InPlaceTurn, run: (String) -> String) throws -> String {
        guard let turn = step.turn, let process = model.surface.authoredStruct?.processes.first, let checked = process.plan,
              checked.turns.indices.contains(turn.index)
        else { throw unsupported("an in-place process turn without a checked plan") }
        // A false `assert` in the turn stops the program; under a check it is recorded instead.
        let call = "_model.`\(step.method)`(\(step.arguments))"
        let paths = checked.turns[turn.index]
        var before = "", stutter = "", standing: String?
        if let check = step.stutter {
            let entry = try location(ofTurn: .init(process: 0, index: turn.index)).ordinal
            let fields: [String]
            switch check {
            case .still: fields = []
            case .compare(let written): fields = written
            }
            before = fields.enumerated().map { "let _was\($0.offset) = _model.\($0.element)\n" }.joined()
            var same = fields.enumerated().map { ", _model.\($0.element) == _was\($0.offset)" }.joined()
            // A turn that said something is a step even where it changed no field.
            if model.effectsType != nil, case .compare = check {
                before += "let _said = _model._swiftTLAOutputs._said.count\n"
                same += ", _model._swiftTLAOutputs._said.count == _said"
            }
            standing = "case .location\(entry) = _at\(same)"
            stutter = "\nif case .location\(entry) = _at\(same) { return false }"
        }
        func destination(_ statements: [Stmt]?) throws -> String {
            guard let statements, statements.count == 1, case .assign(let field, let value, _) = statements[0],
                  field == process.position else { throw unsupported("an in-place step without one destination") }
            return try checkedDestination(value, process: 0)
        }
        if let catches = step.catches {
            // The struct stores a kept value as the machine does: one element while it is given.
            let error = step.keeps == nil ? "_caught.1" : "_caught.2"
            let reply = step.keeps.map { "_model.\($0) = [_caught.1]; " } ?? ""
            return """
            var _given: \(catches.tuple)? = nil
            \(run("_given = try SwiftTLA._authoredResult(\(call))"))
            let _caught = _given!
            if _caught.0 { \(reply)_at = \(try destination(paths.completed)) } else {
                _model.\(catches.property) = [\(error)]; _at = \(try destination(paths.otherwise))
            }
            """
        }
        if let keeps = step.keeps {
            // The struct stores a kept value as the machine does: one element while it is given.
            return """
            \(run("_model.\(keeps) = [try SwiftTLA._authoredResult(\(call))]"))
            _at = \(try destination(paths.completed))
            """
        }
        let here = "_ControlLocation.location\(try location(ofTurn: .init(process: 0, index: turn.index)).ordinal)"
        let (taking, move) = step.optional
            ? ("_turn = try SwiftTLA._authoredResult(\(call))",
               "if let _value = _turn { _at = _value ? \(try destination(paths.completed)) : "
                   + "\(try destination(paths.otherwise)) } else { _at = \(try destination(paths.absent)) }")
            : step.pends && turn.returnsBoolean
            ? ("_turn = try SwiftTLA._authoredResult(\(call))",
               "if case .completed(let _value) = _turn { _at = _value ? \(try destination(paths.completed)) : "
                   + "\(try destination(paths.otherwise)) } else { _at = \(here) }")
            : step.pends
            ? ("_turn = try SwiftTLA._authoredResult(\(call))",
               "if case .completed = _turn { _at = \(try destination(paths.completed)) } else { _at = \(here) }")
            : turn.returnsBoolean
            ? ("_turn = try SwiftTLA._authoredResult(\(call))",
               "_at = _turn ? \(try destination(paths.completed)) : \(try destination(paths.otherwise))")
            : ("try SwiftTLA._authoredStep(\(call))", "_at = \(try destination(paths.completed))")
        let progress = "SwiftTLA.Progress<\(turn.returnsBoolean ? "Swift.Bool" : "Swift.Void")>"
        let declare = step.optional ? "var _turn: Swift.Bool? = nil\n" : step.pends ? "var _turn = \(progress).pending\n"
            : turn.returnsBoolean ? "var _turn = false\n" : ""
        guard step.picks else { return before + declare + run(taking) + "\n" + move + stutter }
        // A pick that stuttered is refused like a refused pick: a run tries the next value, and a check drops that
        // outcome and keeps the others.
        let refuse = standing.map { "; if \($0) { throw SwiftTLA.Refusal(reason: \"The turn changes nothing.\") }" } ?? ""
        return before + declare + run("try SwiftTLA._pickInPlace({ \(taking); \(move)\(refuse) })")
    }

    /// `runToCompletion(maximumSteps:)` for a run that holds the author's struct, `_model`, from its first step to its
    /// end, and for a process the location it stands at, `_at`. While the run holds them, the machine's state keeps an
    /// empty value in place of each collection declared with an array, set or dictionary type, so the struct is the
    /// only holder of those buffers. A step whose every refusal and throw comes before its first write calls the
    /// author's method on `_model` (`InPlaceTurn`): it changes the collections in their own buffers, and a refusal or
    /// error leaves `_model` as it was. Any other step goes through `send`, with the state stored around it.
    /// Every way out of the run stores `_model` back.
    private mutating func authoredRunDeclarations(_ plan: RunToCompletionPlan) throws -> [DeclSyntax] {
        // A step that picks takes its values from the run's picker: the caller's, or a random one (`_pickingChoices`).
        func picking(_ statement: String, _ step: InPlaceTurn) -> String {
            step.picks ? "try SwiftTLA._pickingChoices { \(statement) }" : statement
        }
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
            guard step.turn != nil else {
                let call = "try SwiftTLA._authoredStep(_model.`\(step.method)`())"
                let take = picking(step.picks ? "try SwiftTLA._pickInPlace({ \(call) })" : call, step)
                cases.append("""
                \(pattern)
                    \(admit)
                    try SwiftTLA._RunToCompletion.takeInPlace(at: \(label)) { \(take) }
                """)
                continue
            }
            let take = try inPlaceTake(step) { "try SwiftTLA._RunToCompletion.takeInPlace(at: \(label)) { \(picking($0, step)) }" }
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

    /// How a model holding this one takes the process turn `action`, number `index`, on the author's struct in place,
    /// or nil when the turn runs on a copy: as `inPlaceTurn` decides for a run to completion, and moreover the turn
    /// takes no argument and makes no request (`AuthoredStruct.quietSteps`), so nothing the holder routes after it can
    /// refuse the step.
    func memberInPlaceTurn(_ action: GeneratedMachineAPI.Action, index: Int, quiet: Bool = true) -> InPlaceTurn? {
        guard let authored = model.surface.authoredStruct, authored.processes.count == 1,
              let checked = authored.processes[0].plan, !checked.storesFrames, checked.turns.indices.contains(index),
              let (name, labels, place) = authoredMethod(of: action.compiledAction),
              place?.process == 0, place?.index == index,
              !quiet || authored.quietSteps.contains(name),
              !asksEnabledness(action.compiledAction) else { return nil }
        // A turn that makes a choice runs in place only on a held struct, where the run has a picker or a check's script.
        let picks = !authored.inPlaceSteps.contains(name) && !authored.serviceSteps.contains(name)
        guard !picks || (!quiet && authored.pickingSteps.contains(name)) else { return nil }
        // Each way out of the turn only moves the process, so its destination is resolved (`inPlaceTake`).
        func moves(_ statements: [Stmt]?) -> Bool {
            guard let statements, statements.count == 1, case .assign(let field, _, _) = statements[0] else { return false }
            return field == authored.processes[0].position
        }
        let paths = checked.turns[index]
        // A turn with arguments reads them from the kept values the struct stores; one without takes none.
        var arguments = ""
        if !(action.bindings.isEmpty && labels.isEmpty) {
            guard paths.inputs.count == labels.count, let kept = keptArguments(paths) else { return nil }
            arguments = kept
        }
        guard paths.captures.isEmpty, paths.call == nil else { return nil }
        // A way out that comes back to this turn: the turn may stutter, and the run must tell it from a step.
        func returns(_ statements: [Stmt]?) -> Bool {
            guard let statements, statements.count == 1, case .assign(_, let value, _) = statements[0],
                  case .enumCase(let target, _) = value.kind else { return false }
            return target == index
        }
        let turn: (index: Int, returnsBoolean: Bool)
        // A turn that returns `.pending` stays where it stands: it always may stutter.
        var pends = false, optional = false
        switch authored.processes[0].turns[index].resultKind {
        case .unit where moves(paths.completed): turn = (index, false)
        case .boolean where moves(paths.completed) && moves(paths.otherwise): turn = (index, true)
        case .progressUnit where moves(paths.completed): (turn, pends) = ((index, false), true)
        case .progressBoolean where moves(paths.completed) && moves(paths.otherwise): (turn, pends) = ((index, true), true)
        case .optional where moves(paths.completed) && moves(paths.otherwise) && moves(paths.absent):
            (turn, optional) = ((index, true), true)
        case .value where paths.caught != nil && moves(paths.completed) && moves(paths.otherwise) && !picks:
            // A request in a `do` whose `catch` reads the error: a reply goes to the result's kept value and the
            // process goes on; an error goes to the caught value and the process takes the `catch`.
            guard let kept = keptFields(), let tuple = paths.payload,
                  let caught = kept.first(where: { $0.field == paths.caught }) else { return nil }
            let result = paths.result.flatMap { field in kept.first { $0.field == field } }
            guard paths.result == nil || result != nil else { return nil }
            return InPlaceTurn(method: name, turn: (index, false), arguments: arguments, keeps: result?.property,
                catches: (caught.property, tuple))
        case .value where moves(paths.completed) && paths.otherwise == nil && !picks:
            // The process keeps what the turn gives, in a value the struct stores.
            guard let result = paths.result, let kept = keptFields()?.first(where: { $0.field == result }) else { return nil }
            return InPlaceTurn(method: name, turn: (index, false), arguments: arguments, keeps: kept.property)
        default: return nil
        }
        guard pends || returns(paths.completed) || (turn.returnsBoolean && returns(paths.otherwise))
                || (optional && returns(paths.absent)) else {
            return InPlaceTurn(method: name, turn: turn, arguments: arguments, picks: picks, optional: optional)
        }
        if authored.stillSteps.contains(name) {
            return InPlaceTurn(method: name, turn: turn, arguments: arguments, picks: picks, pends: pends, optional: optional, stutter: .still)
        }
        // A turn that writes is compared field by field: only plain values, since keeping a collection's old value
        // would copy its buffer on the write. A turn that writes a collection still runs in place and counts as a step:
        // a run that only stutters on it reaches the step guard, whose quiet test compares the whole state.
        // Where the gate could not read the whole model, every field may be written.
        let written = authored.writtenFields[name] ?? Set(model.api.variables.map(\.argumentLabel))
        var fields: [String] = []
        for label in written.sorted() {
            guard let field = model.api.variables.first(where: { $0.argumentLabel == label }) else { return nil }
            guard authored.emptyValues[label] == nil else {
                return InPlaceTurn(method: name, turn: turn, arguments: arguments, picks: picks, optional: optional)
            }
            fields.append(field.swiftIdentifier)
        }
        return InPlaceTurn(method: name, turn: turn, arguments: arguments, picks: picks, pends: pends, optional: optional, stutter: .compare(fields))
    }

    /// `_systemTakeInPlace(_:)` of a system member: the turns of its process that run in place (`memberInPlaceTurn`),
    /// each taken on the author's struct, which holds the collections' buffers alone while the method runs, as in
    /// `authoredRunDeclarations`. `hidden` are the machine's fields outside State: where the process stands, and the
    /// requests of the last step, `slot`, which an in-place turn leaves empty. Empty when no turn runs in place.
    func systemTakeInPlaceSource(hidden: [CompiledVariableLayout], slot: VariableID?, configured: String) throws -> String {
        let turns = model.insideTurnActions
        let inPlace = turns.enumerated().compactMap { index, action in
            memberInPlaceTurn(action, index: index).map { (number: index + 1, step: $0) }
        }
        let counters = hidden.filter { $0.id != slot }
        guard !inPlace.isEmpty, let authored = model.surface.authoredStruct, counters.count == 1,
              counters[0].declaration.origin == .programCounter, program.variableTypes[counters[0].id] == .controlLocation
        else { return "" }
        let counter = counters[0].id
        func snapshot(emptying: Bool) -> String {
            let fields = model.api.variables.map { field in
                let empty = emptying ? authored.emptyValues[field.argumentLabel] : nil
                return "\(field.argumentLabel): \(empty ?? "_model.\(field.swiftIdentifier)")"
            }.joined(separator: ", ")
            let rest = hidden.map { ", \(variable($0.id)): " + ($0.id == slot ? "[]" : "_at") }.joined()
            return "Snapshot(state: State(\(fields))\(rest))"
        }
        let cases = try inPlace.map { number, step in
            let entry = try location(ofTurn: .init(process: 0, index: number - 1))
            let take = try inPlaceTake(step) { "guard try SwiftTLA._takeMemberTurnInPlace({ \($0) }) else { return false }" }
            return """
            case \(number):
                guard case .location\(entry.ordinal) = _at else { return false }
                var _model = try Self._authoredModel(_execution\(configured))
                _execution = \(snapshot(emptying: true))
                defer { _execution = \(snapshot(emptying: false)) }
                \(take)
                _model._swiftTLAPosition = Self._authoredPosition\(positionSuffix(of: 0))(_at)
                return true
            """
        }
        return """
        @_documentation(visibility: internal)
        public mutating func _systemTakeInPlace(_ number: SwiftTLA.TLAValue.IntegerLiteralType) throws -> SwiftTLA.TLAValue.BooleanLiteralType? {
            var _at = \(try stateValue(counter, prefix: "_execution."))
            switch number {
            \(cases.joined(separator: "\n"))
            default: return nil
            }
        }
        """
    }

    /// `_authoredTurn(_:on:)` of a system member: each turn of its process that runs in place, taken on the author's
    /// struct `_model` that a running model holds, where the struct's own position says which turn it is at. Unlike
    /// `_systemTakeInPlace(_:)`, a turn here may make requests: the holder's `@Owned` accessor takes them to its
    /// `@Outputs` method inside the same step, and nothing is routed after it that could refuse the step. Nil for a turn
    /// that runs on a copy, false when the process is not at the turn or the turn refuses.
    func authoredTurnSource() throws -> String {
        // A turn on the struct moves the struct's `position`, which its machine reads back: only a struct that tells
        // every place apart can say where the process stands (`locatesPosition`).
        guard let authored = model.surface.authoredStruct, authored.processes.count == 1, locatesPosition else { return "" }
        let turns = model.insideTurnActions
        let direct = turns.enumerated().compactMap { index, action in
            memberInPlaceTurn(action, index: index, quiet: false).map { (number: index + 1, step: $0) }
        }
        guard !direct.isEmpty else { return "" }
        let cases = try direct.map { number, step in
            let entry = try location(ofTurn: .init(process: 0, index: number - 1))
            let take = try inPlaceTake(step) { "guard try SwiftTLA._takeMemberTurnInPlace({ \($0) }) else { return false }" }
            return """
            case \(number):
                guard _model._swiftTLAPosition == Self._authoredPosition\(positionSuffix(of: 0))(.location\(entry.ordinal)) else {
                    return false
                }
                var _at = _ControlLocation.location\(entry.ordinal)
                \(take)
                _model._swiftTLAPosition = Self._authoredPosition\(positionSuffix(of: 0))(_at)
                return true
            """
        }
        return """
        @_documentation(visibility: internal)
        public static func _authoredTurn(_ number: SwiftTLA.TLAValue.IntegerLiteralType, on _model: inout \(model.typeName))
            throws -> SwiftTLA.TLAValue.BooleanLiteralType? {
            switch number {
            \(cases.joined(separator: "\n"))
            default: return nil
            }
        }
        """
    }
}
