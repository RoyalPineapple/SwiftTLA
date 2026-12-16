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
        /// The run sends the action, because its step can have more than one outcome.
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
            } else if model.processTransitionPlans[action.id] != nil {
                path = .straightLine(commitsInPlace: true)
            } else {
                switch stepPath(for: action) {
                case .inPlace: path = .inPlace
                case .straightLine(_, let commits): path = .straightLine(commitsInPlace: commits)
                case .tree(let reason): path = .tree(reason)
                }
            }
            var run: MachineExecutionReport.RunStep?
            if case .plan(let plan) = support, plan.steps.values.contains(where: { $0.compiledAction == action.id }) {
                run = model.processTransitionPlans.isEmpty
                    ? (inlineSteps(of: action).map { .inline(changesInPlace: !inPlaceSites(in: $0).isEmpty) } ?? .send)
                    : .send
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

    private func actionName(_ id: ActionID) -> String { program.layout.actions[id.ordinal].declaration.name }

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
            let terminal = program.layout.actions[action.id.ordinal].isTermination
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
        func body(_ action: GeneratedMachineAPI.Action) -> StepBody? {
            // Process preparations commit through send, including its runtime freshness update.
            model.processTransitionPlans.isEmpty ? bodies[action.compiledAction] : nil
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
        let source = """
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
        return try nativeDeclarations(source) + nativeDeclarations(runStep)
    }
}
