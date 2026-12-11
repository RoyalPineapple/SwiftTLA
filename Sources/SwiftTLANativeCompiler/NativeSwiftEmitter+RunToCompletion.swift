import SwiftParser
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
        /// The run writes the step inline, over the state held in its locals. With `changesInPlace`, at least
        /// one collection write changes the collection in its own buffer, also when the write is in an arm.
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
        let support = runToCompletionSupport()
        let actions = program.behavior.actions.map { action -> MachineExecutionReport.Action in
            let path: MachineExecutionReport.StepPath
            switch stepPath(for: action) {
            case .inPlace: path = .inPlace
            case .straightLine(_, let commits): path = .straightLine(commitsInPlace: commits)
            case .tree(let reason): path = .tree(reason)
            }
            var run: MachineExecutionReport.RunStep?
            if case .plan(let plan) = support, plan.steps.values.contains(where: { $0.compiledAction == action.id }) {
                run = inlineSteps(of: action).map { .inline(changesInPlace: !inPlaceSites(in: $0).isEmpty) } ?? .send
            }
            let enumerated = action.bindings.filter(argumentCheckEnumeratesDomain).map(\.sourceName)
            return .init(name: actionName(action.id), path: path, run: run, argumentChecksEnumeratingDomain: enumerated)
        }
        switch support {
        case .plan: return .init(actions: actions, runToCompletion: .available)
        case .unavailable(let reason): return .init(actions: actions, runToCompletion: .unavailable(reason))
        }
    }

    /// The steps of an action the run writes inline: a straight line with one outcome at most.
    func inlineSteps(of action: CompiledAction) -> [CompactStep]? {
        switch stepPath(for: action) {
        case .inPlace(let steps, _), .straightLine(let steps, commits: true): steps
        case .straightLine, .tree: nil
        }
    }

    /// The collection writes of an inline step that change a collection in its own buffer.
    func inPlaceSites(in steps: [CompactStep]) -> [CollectionWrite.Site] {
        CollectionWrite(steps, allowingConditions: true) {
            nativeSetIdentity(for: $0) == nil && nativeDictionaryIdentities(for: $0) == nil
        }?.sites ?? []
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
    ///
    /// The run holds each state variable in a local and writes a step that has one outcome at most inline,
    /// with the code of its commit: each operand in step order, then the writes, so a step that fails
    /// or cannot run writes nothing. A collection the step changes by one element changes in its own buffer,
    /// also under a condition. Any other step goes through `send`, with the locals stored around it.
    mutating func runToCompletionDeclarations() throws -> [DeclSyntax] {
        guard case .plan(let plan) = runToCompletionSupport() else { return [] }
        let previousContext = checkingContextName
        // A run has no checking context. An operand that needs one fails as it does in `send`.
        checkingContextName = nil
        defer { checkingContextName = previousContext }
        func inline(_ action: GeneratedMachineAPI.Action) -> [CompactStep]? { inlineSteps(of: program[action.compiledAction]) }
        // With no inline step, the state stays in `_execution`, where `send` changes it.
        let usesLocals = plan.steps.values.contains { inline($0) != nil }
        let operands = NativeExpressionFragments()
        var written: Set<VariableID> = []
        var reads: Set<String> = []
        var empties: [VariableID: String] = [:]
        var usesSend = false
        var cases: [String] = []
        for location in program.layout.controlLocations {
            let label = String(reflecting: location.renderedName)
            let pattern = "case .location\(location.id.ordinal):"
            if location.id == plan.end {
                cases.append("\(pattern) return steps")
                continue
            }
            guard let action = plan.steps[location.id] else {
                cases.append("\(pattern) throw SwiftTLA.RunToCompletionError.deadlock(location: \(label))")
                continue
            }
            let admit = "try SwiftTLA._RunToCompletion.admit(steps, limit: maximumSteps, at: \(label))"
            if let steps = inline(action) {
                let step = try inlineStep(steps, location: label, operands: operands)
                written.formUnion(step.written)
                reads.formUnion(step.reads)
                empties.merge(step.empties) { first, _ in first }
                cases.append("\(pattern)\n\(admit)\n// \(action.swiftIdentifier.filter { $0 != "`" })\n\(step.code)")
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
        let body = cases.joined(separator: "\n")
            .replacingOccurrences(of: "#storeLocals", with: ([store] + releaseLocals).joined(separator: "\n"))
            .replacingOccurrences(of: "#loadLocals", with: load.joined(separator: "\n"))
            .replacingOccurrences(of: "#releaseExecution", with: release)
        // One copy of the configuration for the whole run.
        let configuration = reads.contains("configuration") ? "let configuration = self.configuration" : ""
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
            \(configuration)
            \(locals.joined(separator: "\n"))
            \(release)
            \(usesLocals ? "defer { \(store) }" : "")
            var steps: \(nativeIntType) = 0
            while true {
                switch \(usesLocals ? variable(plan.counter) : "_execution." + variable(plan.counter)) {
                \(body)
                }
                steps += 1
            }
        }
        """
        var parser = Parser(source, maximumNestingLevel: 256)
        let file = SourceFileSyntax.parse(from: &parser)
        guard !file.hasError, file.statements.count == 1, let skeleton = file.statements.first?.item.as(DeclSyntax.self) else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native.runToCompletion", expected: "one valid Swift declaration",
                actual: file.hasMaximumNestingLevelOverflow ? "parser nesting limit exceeded" : "invalid generated Swift",
                nextSafeAction: "Report this native code generation failure.")
        }
        let run = operands.assemble(skeleton)
        guard !run.hasError else { throw unsupported("invalid generated run operand") }
        return [run] + (try nativeDeclarations(runStep))
    }

    /// One step written inline over the run's locals.
    private struct InlineStep {
        var code: String
        /// The variables the step can write.
        var written: Set<VariableID>
        /// The variables the step changes in their own buffer, with the empty value that stands in for each.
        var empties: [VariableID: String]
        /// The tokens of the step's operands.
        var reads: Set<String>
    }

    /// The code of one straight-line step over the run's locals. A local function `evaluate` reads the
    /// state as borrowed parameters and evaluates the operands in step order, as the step's commit does,
    /// and returns the staged writes; then the step applies them. So the step's reads see the state
    /// before it, and an operand that throws or a guard that fails leaves every local unchanged.
    private mutating func inlineStep(
        _ steps: [CompactStep], location label: String, operands: NativeExpressionFragments
    ) throws -> InlineStep {
        let sites = inPlaceSites(in: steps)
        var evaluations: [Int: Int] = [:]
        var assignments: [Int: Int] = [:]
        for (ordinal, site) in sites.enumerated() {
            evaluations[site.evaluation] = ordinal
            assignments[site.assignment] = ordinal
        }
        // A variable written once outside any arm is staged in a constant; otherwise in an optional.
        var plainWrites: [VariableID: Int] = [:]
        var armWrites: Set<VariableID> = []
        do {
            var depth = 0
            for (index, step) in steps.enumerated() {
                switch step {
                case .write(let id, _, _) where assignments[index] == nil:
                    if depth == 0, plainWrites[id] == nil, !armWrites.contains(id) {
                        plainWrites[id] = index
                    } else {
                        armWrites.insert(id)
                        plainWrites[id] = nil
                    }
                case .condition: depth += 1
                case .end: depth -= 1
                default: break
                }
            }
        }
        var result = InlineStep(code: "", written: [], empties: [:], reads: [])
        var lines: [String] = []
        var staging: [String] = []
        var staged: [(name: String, type: String)] = []
        var applies: [String] = []
        var depth = 0
        var bindings: [(name: String, line: Int)] = []
        var read: Set<String> = []
        func source(of value: CompiledExpression) throws -> String {
            let operand = try compactOperand(value, state: "")
            read.formUnion(operand.tokens)
            return operands.insert(operand.syntax)
        }
        for id in armWrites.sorted(by: { $0.ordinal < $1.ordinal }) {
            let type = try swiftType(program.variableTypes[id]!)
            staging.append("var _next\(id.ordinal): \(type)? = nil")
            staged.append(("_next\(id.ordinal)", "\(type)?"))
            applies.append("if let _next = _next\(id.ordinal) { \(variable(id)) = _next }")
        }
        for (index, step) in steps.enumerated() {
            if let ordinal = evaluations[index] {
                let site = sites[ordinal]
                for operand in site.operands {
                    let name = "_\(operand.role)\(ordinal)", type = try swiftType(operand.value.resultType)
                    lines.append("let \(name): \(type) = \(try source(of: operand.value))")
                    if depth == 0 { staged.append((name, type)) }
                }
                if !site.checkedIndices.isEmpty { read.insert(variable(site.target)) }
                lines += site.checkedIndices.map {
                    "try SwiftTLA._NativeMachineOperations.checkSequenceIndex(_\($0)\(ordinal), count: \(variable(site.target)).count)"
                }
            }
            if let ordinal = assignments[index] {
                let site = sites[ordinal]
                result.written.insert(site.target)
                result.empties[site.target] = site.empty
                let mutation = site.mutation(of: variable(site.target), key: "_key\(ordinal)", element: "_element\(ordinal)")
                if depth == 0 {
                    applies.append(mutation)
                } else {
                    // The arm's operands go out of scope at its end. A pending tuple carries them to the writes.
                    let names = site.operands.map { "_\($0.role)\(ordinal)" }
                    let types = try site.operands.map { try swiftType($0.value.resultType) }
                    let tuple = names.count == 1 ? names[0] : "(" + names.joined(separator: ", ") + ")"
                    let type = types.count == 1 ? types[0] : "(" + types.joined(separator: ", ") + ")"
                    staging.append("var _pending\(ordinal): \(type)? = nil")
                    staged.append(("_pending\(ordinal)", "\(type)?"))
                    lines.append("_pending\(ordinal) = \(tuple)")
                    applies.append("if let _pending = _pending\(ordinal) {\nlet \(tuple) = _pending\n\(mutation)\n}")
                }
                continue
            }
            if evaluations[index] != nil { continue }
            switch step {
            case .binding(let id, let value, _):
                let name = binder(id)
                bindings.append((name, lines.count))
                lines.append("let \(name) = \(try source(of: value))")
            case .write(let id, let value, _):
                result.written.insert(id)
                if plainWrites[id] == index {
                    let type = try swiftType(program.variableTypes[id]!)
                    lines.append("let _next\(id.ordinal): \(type) = \(try source(of: value))")
                    staged.append(("_next\(id.ordinal)", type))
                    applies.append("\(variable(id)) = _next\(id.ordinal)")
                } else {
                    lines.append("_next\(id.ordinal) = \(try source(of: value))")
                }
            case .predicate(let predicate, _):
                if predicate.booleanConstant != true {
                    lines.append("guard \(try source(of: predicate)) else { throw SwiftTLA.RunToCompletionError.deadlock(location: \(label)) }")
                }
            case .condition(let predicate, _):
                lines.append("if \(try source(of: predicate)) {")
                depth += 1
            case .otherwise:
                lines.append("} else {")
            case .end:
                lines.append("}")
                depth -= 1
            case .choice:
                throw unsupported("choice in a run step")
            }
        }
        // Superseded assignments still evaluate at their original sites and can fail.
        for binding in bindings where !read.contains(binding.name) {
            lines[binding.line] += "\n_ = \(binding.name)"
        }
        // `evaluate` borrows each variable it reads. A closure in an operand then captures a constant.
        let parameters = try program.layout.variables.map(\.id).filter { read.contains(variable($0)) }.map {
            "_ \(variable($0)): \(try swiftType(program.variableTypes[$0]!))"
        }
        let arguments = program.layout.variables.map(\.id).filter { read.contains(variable($0)) }.map(variable)
        func tuple(_ parts: [String]) -> String { parts.count == 1 ? parts[0] : "(" + parts.joined(separator: ", ") + ")" }
        let call = "try evaluate(\(arguments.joined(separator: ", ")))"
        result.code = """
        @inline(__always) func evaluate(\(parameters.joined(separator: ", "))) throws -> \(tuple(staged.map(\.type))) {
            \((staging + lines).joined(separator: "\n"))
            return \(tuple(staged.map(\.name)))
        }
        \(staged.isEmpty ? call : "let \(tuple(staged.map(\.name))) = \(call)")
        \(applies.joined(separator: "\n"))
        """
        result.reads = read
        return result
    }
}
