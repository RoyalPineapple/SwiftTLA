import SwiftTLA
import SwiftTLACheckedModel
import SwiftSyntax
import enum SwiftTLAGateCore.Gate

extension SwiftEmitter {
    struct CheckedTurn {
        let entry: String
        let call: String
        let destination: String
        /// The method returns `Progress` into `_turn`: a pending result that changes nothing is no successor.
        let pends: Bool
    }

    /// The model's processes in reading order.
    var authoredProcesses: [SwiftTLACheckedModel.Model.Process] { model.surface.authoredStruct?.processes ?? [] }

    /// What ends each generated name that belongs to process `process`: nothing when the model has one process.
    func positionSuffix(of process: Int) -> String {
        Gate.NativeStorage.Position.suffix(of: authoredProcesses[process].name.swift, several: authoredProcesses.count > 1)
    }

    /// Where process `process` stands, when the machine keeps it: one counter for each process, in reading order.
    func counter(of process: Int) -> CompiledVariableLayout? {
        let counters = program.layout.variables.filter { $0.declaration.origin == .programCounter }
        guard authoredProcesses.count > 1 else { return counters.first }
        // With several processes each counter is named after its process's position field.
        let name = AlgorithmLowerer.counterName(ofProcess: authoredProcesses[process].formalName)
        return counters.first { $0.declaration.name == name }
    }

    /// The ordinary machine and the in-place loop select the same physical label.
    func checkedDestination(_ value: SwiftTLACheckedModel.Expr, process: Int) throws -> String {
        guard let plan = authoredProcesses[process].plan, case .enumCase(let index, _) = value.kind else {
            throw unsupported("a process destination")
        }
        if index == plan.turns.count {
            guard let done = model.finishedLocations[process] else {
                throw unsupported("a process return without a finished position")
            }
            return "_ControlLocation.location\(done.id.ordinal)"
        }
        return "_ControlLocation.location\(try location(ofTurn: .init(process: process, index: index)).ordinal)"
    }

    /// One family member indexes every per-process field. A position can
    /// store its enum key by raw value while a result map uses the enum itself.
    func processKey(_ binding: BinderID?, for field: VariableID) throws -> String? {
        guard let binding else { return nil }
        guard let type = nativeBinderTypes[binding] ?? program.bindingTypes[binding],
              case .dictionary(let key, _)? = program.variableTypes[field] else {
            throw unsupported("a process field without its family key")
        }
        return try projected(binder(binding), from: type, to: key)
    }

    /// The saved locals and waiting flag of a process, by checked field.
    private func processSlots(_ plan: SwiftTLACheckedModel.Model.Process.Plan) throws -> [FieldID: VariableID] {
        var storage = plan.forwarded.merging(plan.locals.map { ($0.field, $0.storageName) }) { name, _ in name }
        if let waiting = plan.waiting, let name = plan.waitingStorageName { storage[waiting] = name }
        return try storage.mapValues { name in
            guard let field = program.layout.variables.first(where: { $0.declaration.name == name }) else {
                throw unsupported("a missing process local")
            }
            return field.id
        }
    }

    /// One value the process passes to a step or tests after it. `field` reads a saved local.
    private func processValue(
        _ value: SwiftTLACheckedModel.Expr, bound: [LocalID: String]?, slots: [FieldID: VariableID], binding: BinderID?,
        field read: (FieldID) throws -> String
    ) throws -> String {
        switch value.kind {
        case .int(let number): return String(number)
        case .bool(let flag): return String(flag)
        case .string(let text): return String(reflecting: text)
        case .parameter:
            guard let binding else { throw unsupported("a process identifier outside a family") }
            return binder(binding)
        case .field(let field): return try read(field)
        case .local(let local):
            guard let name = bound?[local] else { throw unsupported("an unbound process argument") }
            return name
        case .apply(let operation, let operands):
            let parts = try operands.map { try processValue($0, bound: bound, slots: slots, binding: binding, field: read) }
            switch operation {
            case .dictValue:
                let key: String
                if case .field(let field) = operands[0].kind, let slot = slots[field] {
                    key = try processKey(binding, for: slot) ?? parts[1]
                } else {
                    key = parts[1]
                }
                return "(try SwiftTLA._nativeFunctionValue(at: \(key), in: \(parts[0])))"
            case .optionalUnwrap: return "(try SwiftTLA._nativeSequenceHead(\(parts[0])))"
            case .arraySubscript: return "(try SwiftTLA._nativeSequenceElement(\(parts[0]), at: \(parts[1])))"
            case .intLess: return "(\(parts[0]) < \(parts[1]))"
            case .intAdd: return "(\(parts[0]) + \(parts[1]))"
            case .intSubtract: return "(\(parts[0]) - \(parts[1]))"
            case .intMultiply: return "(\(parts[0]) * \(parts[1]))"
            case .equal: return "(\(parts[0]) == \(parts[1]))"
            default: throw unsupported("process argument \(operation)")
            }
        default: throw unsupported("a process argument")
        }
    }

    /// The arguments of a turn, read from the state the turn starts in.
    private func turnArguments(
        _ call: SwiftTLACheckedModel.Model.Process.Plan.Turn, slots: [FieldID: VariableID], binding: BinderID?,
        read: (VariableID) throws -> String
    ) throws -> String {
        let arguments = try call.arguments { value, bound in
            try processValue(value, bound: bound, slots: slots, binding: binding) { field in
                guard let slot = slots[field] else { throw unsupported("a process argument outside the saved locals") }
                return try read(slot)
            }
        }
        guard let arguments else { throw unsupported("a process turn missing a checked argument") }
        return arguments.map { input, value in input.label.map { "\($0): \(value)" } ?? value }.joined(separator: ", ")
    }

    /// The arguments of a turn taken on the author's struct `_model` in place, read from the kept values the struct
    /// stores (`keptFields`). Nil when one is not stored there.
    func keptArguments(_ call: SwiftTLACheckedModel.Model.Process.Plan.Turn) -> String? {
        guard let kept = keptFields(), let plan = authoredProcesses.first?.plan, let slots = try? processSlots(plan) else { return nil }
        let arguments = try? call.arguments { value, bound in
            try processValue(value, bound: bound, slots: slots, binding: nil) { field in
                guard let stored = kept.first(where: { $0.field == field }) else { throw unsupported("a value the struct does not keep") }
                return "_model." + stored.property
            }
        }
        guard let arguments else { return nil }
        return arguments.map { input, value in input.label.map { "\($0): \(value)" } ?? value }.joined(separator: ", ")
    }

    /// The assertions of a process, by the name of their property. Each asks the copy of the author's step
    /// that leaves at a false assertion, in every state where the process waits for that step.
    func turnAssertion(named name: String, function: String, configurationParameters: String, configurationArguments: String) throws -> String? {
        // The assertions are numbered across the processes in reading order.
        let assertions = authoredProcesses.enumerated().flatMap { ordinal, process in
            process.plan.map { plan in plan.turnAssertions.map { (process: ordinal, plan: plan, assertion: $0) } } ?? []
        }
        guard let ordinal = assertions.indices.first(where: { CompilerAssertionName.algorithm(ordinal: $0) == name }) else { return nil }
        let (process, plan, (index, site)) = assertions[ordinal]
        let turn = plan.turns[index]
        let action = program[model.processTurnActions[process][index].compiledAction]
        let binding = action.bindings.first
        func value(_ id: VariableID) throws -> String {
            let whole = try stateValue(id)
            return try processKey(binding?.binder, for: id).map { "(try SwiftTLA._nativeFunctionValue(at: \($0), in: \(whole)))" } ?? whole
        }
        let slots = try processSlots(plan)
        var waits: [String] = []
        if let counter = counter(of: process) {
            let here = try location(ofTurn: .init(process: process, index: index))
            waits.append("SwiftTLA._nativeEqual(\(try value(counter.id)), _ControlLocation.location\(here.ordinal))")
        }
        if let waiting = turn.call.flatMap({ slots[$0.waiting] }) { waits.append("!\(try value(waiting))") }
        let answer = try assertionHolds(turn: .init(process: process, index: index), site: site, binding: binding?.binder,
            configurationArguments: configurationArguments)
        let model = "let _model = try Self._authoredModel(state\(configurationArguments))"
        let waiting = waits.joined(separator: ", ")
        guard let binding else {
            return """
            private static func \(function)(in state: Snapshot\(configurationParameters)) throws -> \(nativeBoolType) {
                \(waits.isEmpty ? "" : "guard \(waiting) else { return true }")
                \(model)
                return \(answer)
            }
            """
        }
        return """
        private static func \(function)(in state: Snapshot\(configurationParameters)) throws -> \(nativeBoolType) {
            \(model)
            for \(binder(binding.binder)) in \(try authoredDomain(binding, of: action, loaded: "_model").values) {
                \(waits.isEmpty ? "" : "guard \(waiting) else { continue }")
                let _holds = \(answer)
                guard _holds else { return false }
            }
            return true
        }
        """
    }

    /// Whether assertion `site` of turn `index` holds when the turn runs from `_model`: the author's method runs under
    /// the record of its asserts, and the site is found by where its call is.
    func assertionHolds(
        turn place: MacroCompilation.ProcessTurn, site: Int, binding: BinderID?, configurationArguments: String
    ) throws -> String {
        guard let plan = authoredProcesses[place.process].plan else { throw unsupported("an assertion outside a process") }
        let at = assertionLocation(plan, turn: place.index, site: site).map { "SwiftTLA.AuthoredBranchLocation" + $0 } ?? "nil"
        let check = "try SwiftTLA._assertionHolds(at: \(at), sites: \(assertionSites(place)), in: _model, "
            + "{ \(try turnCall(turn: place, binding: binding)) })"
        let action = model.processTurnActions[place.process][place.index].compiledAction
        return asksEnabledness(action) ? withEnabledness(check, configurationArguments: configurationArguments) : check
    }

    /// Where assertion `site` of turn `turn` is, the opening parenthesis of its call, or nil when it cannot be placed: a
    /// turn between two awaits runs as a method the macro writes, where `#line` is the expansion's, not the author's.
    private func assertionLocation(_ plan: SwiftTLACheckedModel.Model.Process.Plan, turn: Int, site: Int) -> String? {
        guard plan.assertionSites.indices.contains(site), !plan.turns[turn].isImplicit else { return nil }
        return model.surface.assertionLocations[plan.assertionSites[site]]
    }

    /// The asserts of turn `place` that its claims know, as Swift: the checker reports any other false assert as a
    /// failure of the step at its line. `nil` when one of them cannot be placed, and then any assert counts.
    func assertionSites(_ place: MacroCompilation.ProcessTurn) -> String {
        guard let plan = authoredProcesses[place.process].plan else { return "nil" }
        let places = plan.turnAssertions.filter { $0.turn == place.index }.map {
            assertionLocation(plan, turn: place.index, site: $0.site)
        }
        guard !places.contains(where: { $0 == nil }) else { return "nil" }
        return "[" + places.compactMap { $0.map { "SwiftTLA.AuthoredBranchLocation" + $0 } }.joined(separator: ", ") + "]"
    }

    /// Whether turn `place` reaches an assertion.
    func turnAsserts(_ place: MacroCompilation.ProcessTurn) -> Bool {
        authoredProcesses[place.process].plan?.turnAssertions.contains { $0.turn == place.index } == true
    }

    /// Whether the machine marks the call of `turn`'s method with `_authoredStep`, because the method gives back
    /// nothing the machine reads.
    func runsAsStep(_ turn: SwiftTLACheckedModel.Model.Process.Plan.Turn, receiving: Bool = false) -> Bool {
        receiving || turn.captures.isEmpty && (turn.call != nil || turn.resultKind == .unit)
    }

    /// The author's method of turn `place`, called on `$0` with the turn's arguments.
    func turnCall(turn place: MacroCompilation.ProcessTurn, binding: BinderID?) throws -> String {
        guard let plan = authoredProcesses[place.process].plan else { throw unsupported("an assertion outside a process") }
        let turn = plan.turns[place.index]
        let arguments = try turnArguments(turn, slots: try processSlots(plan), binding: binding, read: { try stateValue($0) })
        let step = "$0.`\(Name.unescaped(turn.name))`(\(arguments))"
        return runsAsStep(turn) ? "try SwiftTLA._authoredStep(\(step))" : "_ = try SwiftTLA._authoredResult(\(step))"
    }

    /// The gate has already followed the procedure calls and assigned every
    /// step to its position. Call the original method once for each choice and
    /// use its actual return to continue from this snapshot.
    func checkedTurn(
        _ call: SwiftTLACheckedModel.Model.Process.Plan.Turn, process ordinal: Int,
        binding: BinderID?, here: String, receiving: Bool = false, on receiver: String = "$0",
        storage: [VariableID: String]? = nil, kept: inout [VariableID: String]
    ) throws -> CheckedTurn {
        let process = authoredProcesses[ordinal]
        guard let plan = process.plan else { throw unsupported("a process turn with no checked call") }
        var written: Set<FieldID> = []
        let locals = plan.locals
        let slots = try processSlots(plan)
        func initial(_ id: VariableID) throws -> String {
            guard let storage else { return try stateValue(id) }
            guard let value = storage[id] else { throw unsupported("a continuation outside the process value") }
            return value
        }
        func slot(_ id: FieldID, before: Bool) throws -> String {
            guard let value = slots[id] else { throw unsupported("a process argument outside the saved locals") }
            return before || !written.contains(id) ? try initial(value) : "_kept\(id.index)"
        }
        func read(_ value: SwiftTLACheckedModel.Expr) throws -> String {
            try processValue(value, bound: nil, slots: slots, binding: binding) { try slot($0, before: false) }
        }
        func write(_ field: FieldID, _ value: String) throws -> String {
            written.insert(field)
            let name = try slot(field, before: false)
            let key = try slots[field].flatMap { try processKey(binding, for: $0) }
            return key.map { "\(name) = SwiftTLA._nativeFunctionUpdated(\(name), at: \($0), to: \(value))" }
                ?? "\(name) = \(value)"
        }
        func move(_ body: [Stmt]) throws -> String {
            try body.map { statement in
                switch statement {
                case .assign(let field, var value, _):
                    if case .apply(.dictSetting, let operands) = value.kind { value = operands[2] }
                    if field != process.position { return try write(field, read(value)) }
                    return "_to = \(try checkedDestination(value, process: ordinal))"
                case .branch(let test, let yes, let no, _):
                    return "if \(try read(test)) {\n\(try move(yes))\n} else {\n\(try move(no))\n}"
                default: throw unsupported("a process continuation")
                }
            }.joined(separator: "\n")
        }
        var invoke = ""
        if !receiving {
            invoke = "\(receiver).`\(call.name)`(\(try turnArguments(call, slots: slots, binding: binding, read: initial)))"
        }
        let saved = (call.call?.result ?? call.result).flatMap { plan.forwarded[$0] == nil ? $0 : nil }
        let capturesLocals = !receiving && !call.captures.isEmpty
        let entry: String, method: String, result: String, progresses: Bool
        switch runsAsStep(call, receiving: receiving) ? .unit : call.resultKind {
        case _ where capturesLocals:
            guard let payload = call.capturePayload else { throw unsupported("a process region without its captured value type") }
            entry = "var _turn: (\(payload))?"
            method = "_turn = .some(try SwiftTLA._authoredResult(\(invoke)))"
            result = "SwiftTLA._handedValue(_turn)"
            progresses = false
        case .unit:
            entry = ""
            method = receiving ? "" : "try SwiftTLA._authoredStep(\(invoke))"
            result = receiving ? "_received" : ""
            progresses = false
        case .progressUnit, .progressBoolean, .progressValue:
            guard let payload = call.payload else { throw unsupported("a progress step without its checked payload") }
            entry = "var _turn = SwiftTLA.Progress<\(payload)>.pending"
            method = "_turn = try SwiftTLA._authoredResult(\(invoke))"
            result = "_value"
            progresses = true
        default:
            if saved == nil && call.otherwise == nil {
                entry = ""
                method = "_ = try SwiftTLA._authoredResult(\(invoke))"
                result = ""
                progresses = false
                break
            }
            guard let payload = call.payload else { throw unsupported("a process step without a payload") }
            entry = "var _turn: (\(payload))?"
            method = "_turn = .some(try SwiftTLA._authoredResult(\(invoke)))"
            result = "SwiftTLA._handedValue(_turn)"
            progresses = false
        }
        var capturedWrites = ""
        if capturesLocals {
            let assignments = try call.captures.map { capture in
                let value = try capture.path.reduce(into: "_captured") { value, field in
                    guard field == 0 || field == 1 else { throw unsupported("a captured process value outside its pair") }
                    value += field == 0 ? ".first" : ".second"
                }
                return try write(capture.field, "[\(value)]")
            }
            capturedWrites = "let _captured = \(result)\n" + assignments.joined(separator: "\n") + "\n"
        }
        var body = ""
        if let invocation = call.call, !receiving {
            body = try write(invocation.waiting, "true") + "\n_to = \(here)"
        } else if capturesLocals {
            body = try move(call.completed)
        } else if let absent = call.absent, let negative = call.otherwise {
            body = """
            if let _present = \(result) {
                if _present { \(try move(call.completed)) } else { \(try move(negative)) }
            } else { \(try move(absent)) }
            """
        } else if let caught = call.caught, let otherwise = call.otherwise {
            // (replied, reply, error) of a request in a `do`: keep the reply and go on in the `do`, or keep the error and
            // go into the `catch`.
            let replied = try saved.map { try write($0, "[\(result).1]") + "\n" } ?? ""
            let failed = try write(caught, "[\(result).\(saved == nil ? 1 : 2)]") + "\n"
            body += "if \(result).0 {\n\(replied)\(try move(call.completed))\n} else {\n\(failed)\(try move(otherwise))\n}"
        } else {
            if let field = saved {
                let stored = call.conditional ? "\(result).map { [$0] } ?? []" : "[\(result)]"
                body += try write(field, stored) + "\n"
            }
            if let otherwise = call.otherwise {
                let condition = call.conditional ? "\(result) != nil" : result
                body += "if \(condition) {\n\(try move(call.completed))\n} else {\n\(try move(otherwise))\n}"
            } else {
                body += try move(call.completed)
            }
        }
        if progresses {
            let pattern = saved != nil || call.otherwise != nil ? ".completed(let _value)" : ".completed"
            body = "if case \(pattern) = _turn {\n\(body)\n} else { _to = \(here) }"
        }
        if let invocation = call.call, receiving {
            body = try write(invocation.waiting, "false") + "\n" + body
        }
        body = capturedWrites + body
        var destination = "let _to: _ControlLocation\n"
        for field in locals.map(\.field) + (plan.waiting.map { [$0] } ?? []) where written.contains(field) {
            let name = try slot(field, before: false)
            destination += "var \(name) = \(try slot(field, before: true))\n"
            if let variable = slots[field] { kept[variable] = name }
        }
        var opening = entry
        if let invocation = call.call, !receiving, let waiting = slots[invocation.waiting] {
            let value = try initial(waiting)
            let pending = try processKey(binding, for: waiting).map { "(try SwiftTLA._nativeFunctionValue(at: \($0), in: \(value)))" } ?? value
            opening = """
                guard !\(pending) else {
                    SwiftTLA._noteRefusal("The process is waiting for an answer")
                    return \(storage == nil ? "()" : "false")
                }

                """ + opening
        }
        return CheckedTurn(entry: opening, call: method, destination: destination + body, pends: progresses)
    }

    /// Delivery transfers only the checked return value and continuation. The
    /// following authored region is reached by the ordinary inside-step schedule.
    func processReceivingDeclarations() throws -> [DeclSyntax] {
        // Only a model with one process awaits a linked member.
        guard let authored = model.surface.authoredStruct, authored.processes.count == 1, let process = authored.processes.first,
              let plan = process.plan, let waitingName = plan.waitingStorageName else { return [] }
        guard let counter = counter(of: 0),
              let waiting = program.layout.variables.first(where: {
                  $0.declaration.name == waitingName
              }) else { throw unsupported("a linked process without its continuation storage") }
        let configured = program.layout.parameters.isEmpty ? "" : ", configuration: configuration"
        // A linked holder and a queued box resume from the same checked
        // continuation. Neither a role nor an output buffer is a saved local.
        let controls = program.layout.variables.filter {
            stateMemberNames[$0.id] == nil && $0.declaration.name != TransitionEffectCall.root
        }
        let shape = try controls.map { field -> String in
            guard let type = program.variableTypes[field.id] else { throw unsupported("a missing continuation type") }
            return "\(variable(field.id)): \(try swiftType(type))"
        }.joined(separator: ", ")
        let counterValue = "state." + variable(counter.id)
        let waitingValue = "state." + variable(waiting.id)
        var cases: [String] = []
        for (index, turn) in plan.turns.enumerated() {
            guard let invocation = turn.call else { continue }
            guard model.processTurnActions[0].indices.contains(index),
                  let resultType = authored.linkedReturns[turn.name], let operation = authored.linkedOperations[turn.name] else {
                throw unsupported("a linked turn missing its checked action signature")
            }
            let binding = program[model.processTurnActions[0][index].compiledAction].bindings.first?.binder
            var family = "guard address.family == nil else { throw SwiftTLA.TransitionEffectError.invalidRequest }"
            if let binding {
                guard let type = nativeBinderTypes[binding] ?? program.bindingTypes[binding] else {
                    throw unsupported("a linked process without its family type")
                }
                let name = binder(binding)
                family = """
                guard let _family = address.family,
                      let \(name) = \(try swiftType(type))(formalValue: _family), \(name).tlaValue == _family
                else { throw SwiftTLA.TransitionEffectError.invalidRequest }
                """
            }
            let here = "_ControlLocation.location\(try location(ofTurn: .init(process: 0, index: index)).ordinal)"
            let key = try processKey(binding, for: counter.id)
            let waitingKey = try processKey(binding, for: waiting.id)
            let standing = key.map { "(try SwiftTLA._nativeFunctionValue(at: \($0), in: \(counterValue)))" } ?? counterValue
            let pending = waitingKey.map { "(try SwiftTLA._nativeFunctionValue(at: \($0), in: \(waitingValue)))" } ?? waitingValue
            var kept: [VariableID: String] = [:]
            for field in controls { kept[field.id] = "state." + variable(field.id) }
            let decision = try checkedTurn(turn, process: 0, binding: binding, here: here, receiving: true, kept: &kept)
            kept[counter.id] = key.map { "SwiftTLA._nativeFunctionUpdated(\(counterValue), at: \($0), to: _to)" } ?? "_to"
            if let slots = process.procedureSlots {
                kept.merge(try procedureVariables(slots, process: 0, destination: "_to", binding: binding)) { $1 }
            }
            let updated = try controls.map { field in
                guard let value = kept[field.id] else { throw unsupported("a missing linked process snapshot field") }
                return "\(variable(field.id)): \(value)"
            }.joined(separator: ", ")
            cases.append("""
            case \(index):
                \(family)
                guard address.service == \(String(reflecting: invocation.role)),
                      address.operation == \(operation),
                      \(standing) == \(here), \(pending)
                else { throw SwiftTLA.TransitionEffectError.invalidRequest }
                let _received = try response.value(as: \(resultType).self)
                \(decision.destination)
                return (\(updated))
            """)
        }
        let slots = controls.map { "\(variable($0.id)): _execution.\(variable($0.id))" }.joined(separator: ", ")
        let hidden = program.layout.variables.filter { stateMemberNames[$0.id] == nil }.map { field in
            let value = field.declaration.name == TransitionEffectCall.root ? "[]" : "_next." + variable(field.id)
            return ", \(variable(field.id)): \(value)"
        }.joined()
        let held: String
        if model.surface.isOwnPart, usesCheckedHeldTurns, let fields = keptFields(), process.family == nil {
            let reads = try controls.map { field in
                guard let value = heldControl(field, on: "_model") else { throw unsupported("an unavailable reply slot") }
                return "\(variable(field.id)): \(value)"
            }.joined(separator: ", ")
            let suffix = positionSuffix(of: 0)
            let writes = fields.map { "_model.\($0.property) = _next.\(variable($0.variable))" }.joined(separator: "\n")
            held = """
            fileprivate static func _heldReceiving(_ response: SwiftTLA.TransitionEffectObservation,
                address: SwiftTLA.LinkedReturnAddress, on _model: inout \(model.typeName)) throws {
                let _next = try Self._resumed(response, address: address, state: (\(reads)))
                _model._swiftTLAPosition\(suffix) = \(positionOwner)._authoredPosition\(suffix)(_next.\(variable(counter.id)))
                \(writes)
            }
            """
        } else {
            held = ""
        }
        return try nativeDeclarations("""
        @_documentation(visibility: internal)
        public func _systemReceiving(_ response: SwiftTLA.TransitionEffectObservation, address: SwiftTLA.LinkedReturnAddress) throws -> Self {
            let _next = try Self._resumed(response, address: address, state: (\(slots)))
            return Self(execution: Snapshot(state: _execution.state\(hidden))\(configured))
        }
        \(held)
        private static func _resumed(_ response: SwiftTLA.TransitionEffectObservation, address: SwiftTLA.LinkedReturnAddress,
                                     state: (\(shape))) throws -> (\(shape)) {
            guard !address.retired, address.process == \(String(reflecting: process.formalName))
            else { throw SwiftTLA.TransitionEffectError.invalidRequest }
            switch address.site {
            \(cases.joined(separator: "\n"))
            default: throw SwiftTLA.TransitionEffectError.invalidRequest
            }
        }
        """)
    }
}
