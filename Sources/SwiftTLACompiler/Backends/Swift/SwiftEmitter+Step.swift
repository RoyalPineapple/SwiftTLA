import SwiftParser
import SwiftSyntax
import SwiftTLA

/// The one body of a step with one outcome at most: `_step<N>`, a function over the state's variables.
///
/// The checker, `send` and `runToCompletion` all run this body. The checker copies the state into locals,
/// calls it and builds the successor from the locals; `send` calls it on the machine's own variables;
/// the run calls it on the variables it holds in locals for the whole run.
struct StepBody {
    /// The state variables the body reads or writes, in layout order. A written variable is `inout`.
    let variables: [(id: VariableID, writes: Bool)]
    /// The variables the body changes in their own buffer, with the empty value that can stand in for each
    /// while it does, so that the caller's local is the buffer's only holder.
    let empties: [VariableID: String]
    /// The body reads or writes the checking context. Without a checking run the caller passes nil, and such
    /// an operand throws `checkingContextRequired`.
    let usesContext: Bool
    /// The body tells which authored arm it took, for the checker's branch evidence.
    let tracksArm: Bool
    /// The step consumes a whole generated State through its field projections.
    let usesTypedState: Bool
    let declaration: DeclSyntax

    var written: Set<VariableID> { Set(variables.filter(\.writes).map(\.id)) }
}

extension SwiftEmitter {
    /// The name of the one body of `action`'s step.
    func stepBodyName(_ action: ActionID) -> String { "_step\(action.ordinal)" }

    func guardRejection(_ predicate: IRExpr, returning result: String = "") -> String {
        let observation = predicate.guardObservation == .queueCapacity ? "context?._recordQueueCapacityRejection()\n" : ""
        return observation + "return" + (result.isEmpty ? "" : " " + result)
    }

    /// A call of `action`'s step body. `value` gives the local an `inout` variable is passed in, or the
    /// expression a read-only variable is read from; `context` and `arm` name the caller's variables.
    /// `payload` gives the action's arguments; by default each is the caller's binding of the same name.
    func stepBodyCall(
        _ body: StepBody, action: CompiledAction, value: (VariableID, Bool) throws -> String,
        payload: [String]? = nil, context: String, arm: String
    ) rethrows -> String {
        precondition(!body.usesTypedState)
        var arguments = try body.variables.map { try ($0.writes ? "&" : "") + value($0.id, $0.writes) }
        arguments += payload ?? action.bindings.map { "\(binder($0.binder)): \(binder($0.binder))" }
        if !machineArguments.isEmpty { arguments.append(machineArguments) }
        if body.usesContext { arguments.append("checking: &\(context)") }
        if body.tracksArm { arguments.append("entering: &\(arm)") }
        return "try Self.\(stepBodyName(action.id))(\(arguments.joined(separator: ", ")))"
    }

    /// `_step<N>` for a straight line of `steps` with one outcome at most.
    ///
    /// A local function `evaluate` reads the variables as borrowed parameters and evaluates the operands
    /// in step order, then returns the staged writes, or nil when a guard fails; then the body applies them.
    /// So every read sees the state before the step, and an operand that throws or a guard that fails leaves
    /// every variable unchanged. A collection changed by one element changes in its own buffer, also under
    /// a condition. An element replaced before statements that read the new array is written early, in the
    /// variable's own buffer, which `evaluate` then takes `inout`; a deferred write puts the old element back
    /// unless the step completes and assigns the new array. The body returns whether the step was enabled.
    mutating func stepBody(
        _ action: CompiledAction, steps: [CompactStep], name actionName: String
    ) throws -> StepBody {
        let previousContext = checkingContextName
        checkingContextName = "context"
        defer { checkingContextName = previousContext }
        let guards = action.guardOutlining.flatMap { $0.calls.isEmpty ? nil : NativeCheckingGuards($0) }
        let operands = NativeExpressionFragments()
        let sites = inPlaceSites(in: steps)
        var evaluations: [Int: Int] = [:]
        var assignments: [Int: Int] = [:]
        // Early replacements, by their binding step and by each step that assigns the binding.
        var earlyWrites: [Int: Int] = [:]
        var publications: [Int: Int] = [:]
        for (ordinal, site) in sites.enumerated() {
            if site.isEarly {
                earlyWrites[site.evaluation] = ordinal
                for index in site.publications { publications[index] = ordinal }
                continue
            }
            evaluations[site.evaluation] = ordinal
            assignments[site.assignment] = ordinal
        }
        // A variable written once outside any arm is staged in a constant; otherwise in an optional.
        var plainWrites: [VariableID: Int] = [:]
        var armWrites: Set<VariableID> = []
        var armSteps: Set<Int> = []
        do {
            var depth = 0
            for (index, step) in steps.enumerated() {
                if depth > 0 { armSteps.insert(index) }
                switch step {
                case .write(let id, _, _) where assignments[index] == nil && publications[index] == nil:
                    if !armSteps.contains(index), plainWrites[id] == nil, !armWrites.contains(id) {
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
        // The arm names the outcome's origin for a checking run.
        let tracksArm = !branchLocations.isEmpty && steps.contains {
            if case .predicate(let predicate, _) = $0 { predicate.authoredArmOffset != nil } else { false }
        }
        var written: Set<VariableID> = []
        var empties: [VariableID: String] = [:]
        var lines: [String] = []
        var staging: [String] = []
        var staged: [(name: String, type: String)] = []
        var applies: [String] = []
        var bindings: [(name: String, line: Int)] = []
        var read: Set<String> = []
        // The variables `evaluate` writes early, in their own buffers.
        var mutated: Set<VariableID> = []
        var history = NativeWriteHistory()
        func operand(of value: IRExpr, guarding: Bool = false) throws -> (source: String, canThrow: Bool) {
            let operand = try compactOperand(value, state: "")
            read.formUnion(operand.tokens)
            if guarding { try guards?.record(value, source: operand.source, emitter: self) }
            return (operands.insert(operand.syntax), operand.tokens.contains("try"))
        }
        func source(of value: IRExpr, guarding: Bool = false) throws -> String {
            try operand(of: value, guarding: guarding).source
        }
        for id in armWrites.sorted(by: { $0.ordinal < $1.ordinal }) {
            let type = try swiftType(program.variableTypes[id]!)
            staging.append("var _next\(id.ordinal): \(type)? = nil")
            staged.append(("_next\(id.ordinal)", "\(type)?"))
            applies.append("if let _next = _next\(id.ordinal) { \(variable(id)) = _next }")
        }
        for (ordinal, site) in sites.enumerated() where site.isEarly {
            let element = try swiftType(site.element.resultType), target = variable(site.target)
            staging.append("""
            var _restore\(ordinal): (\(nativeIntType), \(element))? = nil
            var _published\(ordinal) = false
            defer {
                if let _restore = _restore\(ordinal), !(_completed && _published\(ordinal)) {
                    SwiftTLA._nativeSequenceReplaceInPlace(&\(target), at: _restore.0, with: _restore.1)
                }
            }
            """)
        }
        if !earlyWrites.isEmpty { staging.insert("var _completed = false", at: 0) }
        if tracksArm {
            staging.append("var _arm: \(nativeIntType)? = nil")
            staged.append(("_arm", "\(nativeIntType)?"))
            applies.append("entering = _arm")
        }
        for (index, step) in steps.enumerated() {
            if let ordinal = earlyWrites[index] {
                let site = sites[ordinal], target = variable(site.target)
                guard let key = site.key else { throw unsupported("early element replacement without an index") }
                read.insert(target)
                mutated.insert(site.target)
                written.insert(site.target)
                empties[site.target] = site.empty
                let keyValue = try source(of: key), element = try source(of: site.element)
                let elementType = try swiftType(site.element.resultType)
                let check = "try SwiftTLA._nativeCheckSequenceIndex(_key\(ordinal), in: \(target))"
                let definition = step.writeDefinition
                if let definition {
                    history.failures.insert(definition.binder)
                    lines.append("let _key\(ordinal): \(nativeIntType)")
                    lines.append("let _element\(ordinal): \(elementType)")
                    let evaluation = ["_key\(ordinal) = \(keyValue)", "_element\(ordinal) = \(element)", check]
                    lines.append(reachedWriteEvaluationSource(evaluation.joined(separator: "\n"),
                        definition: definition, action: action.id))
                } else {
                    lines.append("let _key\(ordinal): \(nativeIntType) = \(keyValue)")
                    lines.append("let _element\(ordinal): \(elementType) = \(element)")
                    lines.append(check)
                }
                lines.append("_restore\(ordinal) = (_key\(ordinal), SwiftTLA._nativeSequenceElementAtCheckedIndex(\(target), at: _key\(ordinal)))")
                lines.append("\(site.mutation(of: target, key: "_key\(ordinal)", element: "_element\(ordinal)"))")
                if let definition, case .binding(_, let value, _) = step {
                    history.record(definition, on: lines.count - 1, value: target, type: value.resultType)
                }
                if let alias = site.alias {
                    // Later statements read the binding: the buffer just written.
                    let name = binder(alias)
                    bindings.append((name, lines.count))
                    lines.append("let \(name) = \(target)")
                }
                continue
            }
            if let ordinal = publications[index] {
                lines.append("_published\(ordinal) = true")
                continue
            }
            if let ordinal = evaluations[index] {
                let site = sites[ordinal]
                let definition = step.writeDefinition
                let evaluated = try site.operands.map { part in
                    (name: "_\(part.role)\(ordinal)", type: try swiftType(part.value.resultType), rhs: try operand(of: part.value))
                }
                let checks = site.checkedIndices.map {
                    "try SwiftTLA._nativeCheckSequenceIndex(_\($0)\(ordinal), in: \(variable(site.target)))"
                }
                if !checks.isEmpty { read.insert(variable(site.target)) }
                for part in evaluated where !armSteps.contains(site.assignment) {
                    // A conditional write returns a pending value even if its operand was evaluated outside the arm.
                    staged.append((part.name, part.type))
                }
                if let definition, !checks.isEmpty || evaluated.contains(where: { $0.rhs.canThrow }) {
                    history.failures.insert(definition.binder)
                    lines += evaluated.map { "let \($0.name): \($0.type)" }
                    let assignments = evaluated.map { "\($0.name) = \($0.rhs.source)" }
                    lines.append(reachedWriteEvaluationSource((assignments + checks).joined(separator: "\n"),
                        definition: definition, action: action.id))
                } else {
                    lines += evaluated.map { "let \($0.name): \($0.type) = \($0.rhs.source)" } + checks
                }
                if let definition, case .binding(_, let value, _) = step {
                    let source = variable(site.target)
                    history.projections.append(.init(binding: definition.binder, line: lines.count - 1, reads: source) { emitter in
                        let key = "_key\(ordinal)", element = "_element\(ordinal)"
                        // The recorder's autoclosure builds the snapshot only when history is active.
                        let snapshot: String
                        switch site.mutation {
                        case .append:
                            snapshot = "SwiftTLA._nativeSequenceAppend(\(source), \(element))"
                        case .replaceElement:
                            snapshot = "SwiftTLA._nativeSequenceReplacing(\(source), at: \(key), with: \(element))"
                        case .swapElements:
                            snapshot = "SwiftTLA._nativeSequenceSwapping(\(source), at: \(key), and: \(element))"
                        case .insert, .remove, .update, .insertKey, .removeKey:
                            snapshot = """
                            {
                                var _historyValue = \(source)
                                \(site.mutation(of: "_historyValue", key: key, element: element))
                                return _historyValue
                            }()
                            """
                        }
                        return try emitter.reachedWriteSource(definition, value: snapshot, type: value.resultType)
                    })
                }
            }
            if let ordinal = assignments[index] {
                let site = sites[ordinal]
                written.insert(site.target)
                empties[site.target] = site.empty
                let mutation = site.mutation(of: variable(site.target), key: "_key\(ordinal)", element: "_element\(ordinal)")
                if !armSteps.contains(site.assignment) {
                    applies.append(mutation)
                } else {
                    // A pending value records both which write was reached and its evaluated operands.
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
            case .binding(let definition, let value, _):
                let name = binder(definition.binder)
                let rhs = try operand(of: value)
                bindings.append((name, lines.count))
                lines.append(try actionBindingEvaluationSource(definition, action: action.id, source: rhs.source,
                    type: value.resultType, canThrow: rhs.canThrow))
                if definition.target != nil {
                    if rhs.canThrow { history.failures.insert(definition.binder) }
                    history.record(definition, on: lines.count - 1, value: name, type: value.resultType)
                }
            case .write(let id, let value, _):
                written.insert(id)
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
                    if predicate.guardObservation == .queueCapacity { read.insert("context") }
                    let rejection = guardRejection(predicate, returning: "nil")
                    lines.append("guard \(try source(of: predicate, guarding: true)) else { \(rejection) }")
                }
                if tracksArm, let offset = predicate.authoredArmOffset {
                    lines.append("_arm = _arm == nil ? \(offset) : -1")
                }
            case .condition(let predicate, _):
                lines.append("if \(try source(of: predicate)) {")
            case .otherwise:
                lines.append("} else {")
            case .end:
                lines.append("}")
            case .choice:
                throw unsupported("choice in a one-outcome step")
            }
        }
        let projections = history.retainedProjections(in: action.body)
        read.formUnion(projections.map(\.reads))
        // Superseded assignments still evaluate at their original sites and can fail.
        for binding in bindings where !read.contains(binding.name) {
            lines[binding.line] += "\n_ = \(binding.name)"
        }
        for projection in projections {
            lines[projection.line] += "\n" + (try projection.source(self))
        }
        if !projections.isEmpty { staging.insert(writeHistoryScopeSource, at: 0) }
        let usesContext = read.contains("context") || !history.failures.isEmpty
        let order = program.layout.variables.map(\.id)
        let variables = order.filter { read.contains(variable($0)) || written.contains($0) }.map { (id: $0, writes: written.contains($0)) }
        // `evaluate` borrows each variable it reads. A closure in an operand then captures a constant.
        let evaluated = order.filter { read.contains(variable($0)) }
        let evaluateParameters = try evaluated.map {
            "_ \(variable($0)): \(mutated.contains($0) ? "inout " : "")\(try swiftType(program.variableTypes[$0]!))"
        }
        var parameters = try variables.map {
            "_ \(variable($0.id)): \($0.writes ? "inout " : "")\(try swiftType(program.variableTypes[$0.id]!))"
        }
        parameters += try action.bindings.map { "\(binder($0.binder)): \(try swiftType(program.bindingTypes[$0.binder]!))" }
        if !machineParameters.isEmpty { parameters.append(machineParameters) }
        if usesContext { parameters.append("checking context: inout CheckingContext<CheckingRegisters>?") }
        if tracksArm { parameters.append("entering: inout \(nativeIntType)?") }
        func tuple(_ parts: [String]) -> String { parts.count == 1 ? parts[0] : "(" + parts.joined(separator: ", ") + ")" }
        let call = "try evaluate(\(evaluated.map { (mutated.contains($0) ? "&" : "") + variable($0) }.joined(separator: ", ")))"
        let result = staged.isEmpty ? "()" : tuple(staged.map(\.type))
        let take = staged.isEmpty
            ? "guard \(call) != nil else { return false }"
            : "guard case let \(tuple(staged.map(\.name)))? = \(call) else { return false }"
        let source = """
        /// \(actionName): the step's one body. The checker, `send` and the run all take the step through it.
        @inline(__always)
        private static func \(stepBodyName(action.id))(\(parameters.joined(separator: ", "))) throws -> \(nativeBoolType) {
            @inline(__always) func evaluate(\(evaluateParameters.joined(separator: ", "))) throws -> \(result)? {
                \((staging + lines + (mutated.isEmpty ? [] : ["_completed = true"])).joined(separator: "\n"))
                return \(staged.isEmpty ? "()" : tuple(staged.map(\.name)))
            }
            \(take)
            \(applies.joined(separator: "\n"))
            return true
        }
        """
        var parser = Parser(source, maximumNestingLevel: 256)
        let file = SourceFileSyntax.parse(from: &parser)
        guard !file.hasError, file.statements.count == 1, let skeleton = file.statements.first?.item.as(DeclSyntax.self) else {
            throw CompilationDiagnostic(code: .unsupportedGeneratedValueShape, stage: .validation,
                path: "native.action.step.\(action.id.ordinal)", expected: "one valid Swift declaration",
                actual: file.hasMaximumNestingLevelOverflow ? "parser nesting limit exceeded" : "invalid generated Swift",
                nextSafeAction: "Report this native code generation failure.")
        }
        let assembled = operands.assemble(skeleton)
        guard !assembled.hasError else { throw unsupported("invalid generated step operand") }
        return StepBody(variables: variables, empties: empties, usesContext: usesContext, tracksArm: tracksArm,
            usesTypedState: false, declaration: guards?.outlining(assembled) ?? assembled)
    }
}
