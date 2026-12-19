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

    /// How `runToCompletion(maximumSteps:)` takes a step.
    package enum RunStep: Hashable, Sendable {
        /// The run calls the step's one body (the body the checker and `send` take) over the state held in its
        /// locals. With `changesInPlace`, at least one collection write changes the collection in its own buffer,
        /// also when the write is in an arm.
        case inline(changesInPlace: Bool)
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
        package let path: StepPath
        /// How the run takes the action's step; nil without a run, and for the action that ends the algorithm.
        package let run: RunStep?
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
            let path: MachineExecutionReport.StepPath
            if let plan = model.fieldIdentityPlans[action.id] {
                path = plan.deferredCollectionWrites.isEmpty ? .straightLine(commitsInPlace: true) : .inPlace
            } else {
                switch stepPath(for: action) {
                case .inPlace: path = .inPlace
                case .straightLine(_, let commits): path = .straightLine(commitsInPlace: commits)
                case .tree(let reason): path = .tree(reason)
                }
            }
            var run: MachineExecutionReport.RunStep?
            if case .plan(let plan) = support, let step = plan.steps.values.first(where: { $0.compiledAction == action.id }) {
                if authoredMethod(of: action.id) != nil {
                    // A step of the author's method has no generated body: the run holds the struct, or sends the action.
                    run = inPlaceTurn(step, plan: plan) == nil ? .send : .authoredInPlace
                } else {
                    run = inlineSteps(of: action).map { .inline(changesInPlace: !inPlaceSites(in: $0).isEmpty) } ?? .send
                }
            }
            let enumerated = action.bindings.filter(argumentCheckEnumeratesDomain).map(\.sourceName)
            return .init(name: actionName(action.id), path: path, run: run, argumentChecksEnumeratingDomain: enumerated)
        }
        switch support {
        case .plan: return .init(actions: actions, runToCompletion: .available)
        case .unavailable(let reason): return .init(actions: actions, runToCompletion: .unavailable(reason))
        }
    }

    /// The steps of an action with one step body: a straight line with one outcome at most.
    func inlineSteps(of action: CompiledAction) -> [CompactStep]? {
        switch stepPath(for: action) {
        case .inPlace(let steps, _), .straightLine(let steps, commits: true): steps
        case .straightLine, .tree: nil
        }
    }

    /// The collection writes of a step body that change a collection in its own buffer.
    func inPlaceSites(in steps: [CompactStep]) -> [CollectionWrite.Site] {
        CollectionWrite(steps, allowingConditions: true) {
            nativeSetIdentity(for: $0) == nil && nativeDictionaryIdentities(for: $0) == nil
        }?.sites ?? []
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
            guard let field = program.layout.variables.first(where: { $0.declaration.name == "pc" }),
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
            guard let location = controlEntry(of: action, counter: counter, terminal: terminal && counters.isEmpty),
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

    /// `runToCompletion(maximumSteps:)`, for a program that is one sequential algorithm.
    ///
    /// The run holds each state variable in a local and takes a step that has one outcome at most through
    /// its one body, `_step<N>`, over those locals: the body the checker and `send` take too. A collection
    /// the step changes by one element changes in its own buffer, which only the local holds.
    /// Any other step goes through `send`, with the locals stored around it.
    mutating func runToCompletionDeclarations(bodies: [ActionID: StepBody]) throws -> [DeclSyntax] {
        guard case .plan(let plan) = runToCompletionSupport() else { return [] }
        if plan.steps.values.contains(where: { inPlaceTurn($0, plan: plan) != nil }) {
            return try authoredRunDeclarations(plan)
        }
        func body(_ action: GeneratedMachineAPI.Action) -> StepBody? {
            bodies[action.compiledAction]
        }
        // With no step body, the state stays in `_execution`, where `send` changes it.
        let usesLocals = plan.steps.values.contains { body($0) != nil }
        var written: Set<VariableID> = []
        var empties: [VariableID: String] = [:]
        var usesSend = false
        var usesContext = false
        var tracksArm = false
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
            if let step = body(action) {
                written.formUnion(step.written)
                empties.merge(step.empties) { first, _ in first }
                usesContext = usesContext || step.usesContext
                tracksArm = tracksArm || step.tracksArm
                // A run has no checking context. An operand that needs one fails as it does in `send`.
                let call = stepBodyCall(step, action: program[action.compiledAction], value: { id, _ in variable(id) },
                    context: "_noContext", arm: "_arm")
                cases.append("""
                \(pattern)
                    \(admit)
                    guard \(call) else {
                        throw SwiftTLA.RunToCompletionError.deadlock(location: \(label))
                    }
                """)
            } else {
                usesSend = true
                let name = String(reflecting: action.swiftIdentifier.filter { $0 != "`" })
                let send = "try _runStep(.\(action.swiftIdentifier), named: \(name), at: \(label))"
                guard usesLocals else {
                    cases.append("\(pattern)\n\(admit)\n\(send)")
                    continue
                }
                cases.append("""
                \(pattern)
                    \(admit)
                    #storeLocals
                    do {
                        \(send)
                    } catch {
                        #loadLocals
                        throw error
                    }
                    #loadLocals
                    #releaseExecution
                """)
            }
        }
        let variables = usesLocals ? program.layout.variables.map(\.id) : []
        let locals = try variables.map { id in
            "\(usesSend || written.contains(id) ? "var" : "let") \(variable(id)) = \(try stateValue(id, prefix: "_execution."))"
        }
        let load = try variables.map { "\(variable($0)) = \(try stateValue($0, prefix: "_execution."))" }
        let store = usesLocals ? "_execution = " + executionState { variable($0) } : ""
        // Each buffer a step changes in place leaves `_execution`, so the local is its only holder.
        let release = empties.isEmpty ? "" : "_execution = " + executionState { empties[$0] ?? variable($0) }
        let releaseLocals = variables.compactMap { id in empties[id].map { "\(variable(id)) = \($0)" } }
        let cased = cases.joined(separator: "\n")
            .replacingOccurrences(of: "#storeLocals", with: ([store] + releaseLocals).joined(separator: "\n"))
            .replacingOccurrences(of: "#loadLocals", with: load.joined(separator: "\n"))
            .replacingOccurrences(of: "#releaseExecution", with: release)
        // One copy of the configuration for the whole run.
        let configuration = usesLocals && !machineArguments.isEmpty ? "let configuration = self.configuration" : ""
        let setup = ([configuration] + locals + [release, usesLocals ? "defer { \(store) }" : "",
            usesContext ? "var _noContext: CheckingContext<CheckingRegisters>? = nil" : "",
            tracksArm ? "var _arm: \(nativeIntType)? = nil" : ""]).filter { !$0.isEmpty }
        let source = """
        \(runToCompletionDocumentation)
        public mutating func runToCompletion(maximumSteps: \(nativeIntType)) throws -> \(nativeIntType) {
            \(setup.joined(separator: "\n"))
            var steps: \(nativeIntType) = 0
            while true {
                switch \(try usesLocals ? variable(plan.counter) : stateValue(plan.counter, prefix: "_execution.")) {
                \(cased)
                }
                steps += 1
            }
        }
        """
        return try nativeDeclarations(source) + nativeDeclarations(usesSend ? runStepDeclaration : "")
    }

    private var runToCompletionDocumentation: String {
        """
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
    /// machine's state is the struct's stored properties and, for a process, where the process stands, and the struct
    /// needs nothing from a check, such as `Checking.level`.
    func authoredRunHolds(_ plan: RunToCompletionPlan) -> Bool {
        guard model.loadsAuthoredState, let authored = model.surface.authoredStruct, !authored.readsCheckingLevel,
              authored.process?.procedures == nil,
              plan.steps.values.allSatisfy({ authoredMethod(of: $0.compiledAction) != nil }) else { return false }
        // A process stands at a location the machine keeps outside State; a model without one keeps `pc` in State.
        let counterInState = stateMemberNames[plan.counter] != nil
        return (authored.process == nil) == counterInState
            && program.layout.variables.allSatisfy { stateMemberNames[$0.id] != nil || $0.id == plan.counter }
    }

    /// How the run takes `step` on the author's struct it holds, or nil when the step runs on a copy through `send`:
    /// it can refuse or throw after it writes, it makes a choice, it takes an argument, or it asks `isEnabled`.
    func inPlaceTurn(_ step: GeneratedMachineAPI.Action, plan: RunToCompletionPlan) -> InPlaceTurn? {
        guard authoredRunHolds(plan), let authored = model.surface.authoredStruct,
              let (name, labels) = authoredMethod(of: step.compiledAction), labels.isEmpty,
              authored.actions[name]?.refusesBeforeWriting == true,
              program.behavior.enabledActionDependencies[step.compiledAction]?.isEmpty != false else { return nil }
        guard let process = authored.process else { return InPlaceTurn(method: name, turn: nil) }
        guard let index = process.turns.firstIndex(where: { $0.name == name }) else { return nil }
        switch process.turns[index].result {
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
        var usesProcess = false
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
            usesProcess = true
            // The turn that follows is learned before the step runs, so nothing can fail after the step writes.
            func next(_ result: String) -> String {
                "try Self._turnLocation(Self._processControl.next(after: \(turn.index)\(result), running: _process))"
            }
            let take: String
            if turn.returnsBoolean {
                take = """
                let _onTrue = \(next(", result: true"))
                let _onFalse = \(next(", result: false"))
                var _turn = false
                try SwiftTLA._RunToCompletion.takeInPlace(at: \(label)) { _turn = try SwiftTLA._authoredResult(\(call)) }
                _at = _turn ? _onTrue : _onFalse
                """
            } else {
                take = """
                let _to = \(next(""))
                try SwiftTLA._RunToCompletion.takeInPlace(at: \(label)) { try SwiftTLA._authoredStep(\(call)) }
                _at = _to
                """
            }
            cases.append("""
            \(pattern)
                \(admit)
                \(take)
                _model._swiftTLAPosition = Self._authoredPosition(_at)
            """)
        }
        let process = authored.process.map {
            "let _process: @Sendable () async throws -> Void = { try await \(model.surface.typeName).`\($0.name)`() }"
        }
        let setup = ["var _model = try Self._authoredModel(_execution\(configuration))", hidden ? "var _at = \(position)" : "",
            usesProcess ? process ?? "" : "", release, "defer { \(store) }"].filter { !$0.isEmpty }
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
