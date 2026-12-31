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
        let canStay: Bool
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
    private func checkedDestination(_ value: SwiftTLACheckedModel.Expr, process: Int) throws -> ControlLocationID {
        guard let plan = authoredProcesses[process].plan, case .enumCase(let index, _) = value.kind else {
            throw unsupported("a process destination")
        }
        if index == plan.turns.count {
            guard let done = model.finishedLocations[process] else {
                throw unsupported("a process return without a finished position")
            }
            return done.id
        }
        return try location(ofTurn: .init(process: process, index: index))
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

    /// One value the process passes to a step or tests after it: a literal, the process identifier, a saved local as
    /// `field` reads it, or a loop counter's test and step. Any other argument runs in the step's entry, the gate's method
    /// that calls the step with the author's argument text.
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
            default: throw unsupported("process argument \(operation)")
            }
        default: throw unsupported("a process argument")
        }
    }

    /// The authored inputs followed by the choice script and assertion recorder.
    static func attemptArguments(_ values: [String], choices: String = "_choices", assertions: String = "_assertions") -> String {
        (values + ["_swiftTLAChoices: \(choices)", "_swiftTLAAssertions: \(assertions)"]).joined(separator: ", ")
    }

    /// The arguments of a turn, read from the state the turn starts in: the step's, or what its entry takes.
    private func turnArguments(
        _ call: SwiftTLACheckedModel.Model.Process.Plan.Turn, slots: [FieldID: VariableID], binding: BinderID?,
        services: String, read: (VariableID) throws -> String
    ) throws -> [String] {
        let arguments = try call.arguments { value, bound in
            try processValue(value, bound: bound, slots: slots, binding: binding) { field in
                guard let slot = slots[field] else { throw unsupported("a process argument outside the saved locals") }
                return try read(slot)
            }
        }
        guard let arguments else { throw unsupported("a process turn missing a checked argument") }
        var values = arguments.map { label, value in label.map { "\($0): \(value)" } ?? value }
        if call.isServiceReply { values.append("_swiftTLACalls: " + services) }
        return values
    }

    /// Only a process waiting at this site demands its binding. The ordinary
    /// producer reports the first failed assertion of each attempted choice.
    func turnAssertion(named name: String, function: String, configurationParameters: String) throws -> String? {
        // The assertions are numbered across the processes in reading order.
        let assertions = authoredProcesses.enumerated().flatMap { ordinal, process in
            process.plan.map { plan in plan.turnAssertions.map { (process: ordinal, plan: plan, assertion: $0) } } ?? []
        }
        guard let ordinal = assertions.indices.first(where: { CompilerAssertionName.algorithm(ordinal: $0) == name }) else { return nil }
        let (process, plan, (index, site)) = assertions[ordinal]
        let turn = plan.turns[index]
        let api = model.processTurnActions[process][index]
        let action = program[api.compiledAction]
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
        let at = assertionLocation(plan, turn: index, site: site).map { "SwiftTLA.AuthoredBranchLocation" + $0 } ?? "nil"
        return try assertionCheck(function, at: at, of: api, waits: waits, configurationParameters: configurationParameters)
    }

    /// An `assert` in an `@Action`, named as the export numbers it (`CompilerAssertionName.step`). The check runs the
    /// author's method for each value of its parameters and asks whether that `assert` failed on a way through it.
    func stepAssertion(named name: String, function: String, configurationParameters: String) throws -> String? {
        for api in model.api.actions {
            let action = program[api.compiledAction]
            let prefix = String(CompilerAssertionName.step(label: action.declaration.name, ordinal: 0).dropLast())
            guard name.hasPrefix(prefix), let ordinal = Int(name.dropFirst(prefix.count)),
                  let method = authoredMethod(of: api.compiledAction), method.turn == nil else { continue }
            // Each assertion the body reaches has its own claim, in the same order. A count that differs places none.
            let sites = model.surface.actionAssertions[method.name] ?? []
            let claims = program.behavior.invariants.filter { $0.name.hasPrefix(prefix) && Int($0.name.dropFirst(prefix.count)) != nil }
            let site = sites.count == claims.count && sites.indices.contains(ordinal) ? sites[ordinal] : nil
            let at = site.flatMap { model.surface.assertionLocations[$0] }.map { "SwiftTLA.AuthoredBranchLocation" + $0 } ?? "nil"
            return try assertionCheck(function, at: at, of: api, waits: [], configurationParameters: configurationParameters)
        }
        return nil
    }

    /// `function`, which runs the author's method of `api` for each value of its parameters, in a state where `waits`
    /// hold, and answers whether the `assert` at `at` (any, for `nil`) held on every way through it.
    private func assertionCheck(
        _ function: String, at: String, of api: GeneratedMachineAPI.Action, waits: [String], configurationParameters: String
    ) throws -> String {
        let action = program[api.compiledAction]
        let arguments = api.bindings.filter(\.isPublic).map { "\($0.argumentPrefix)\(binder($0.binder))" }
        let request = hasServiceReplies ? ", requesting: { _ in nil }" : ""
        let answer = """
        try SwiftTLA._AuthoredCursor.holds(at: \(at), on: state, for: .\(api.swiftIdentifier)\(
            arguments.isEmpty ? "" : "(" + arguments.joined(separator: ", ") + ")"), query: query) { action, cursor, accept in
            try state._visitOutcomes(for: action\(request), resuming: cursor, accept)
        }
        """
        guard !action.bindings.isEmpty else {
            let waiting = waits.isEmpty ? "" : "guard \(waits.joined(separator: ", ")) else { return true }\n"
            return assertionFunction(function, configurationParameters: configurationParameters, body: waiting + "return " + answer)
        }
        // One loop for each parameter, the first outermost. The first value whose way through fails answers.
        var body = (waits.isEmpty ? "" : "guard \(waits.joined(separator: ", ")) else { continue }\n")
            + "let _holds = \(answer)\nguard _holds else { return false }"
        for binding in action.bindings.reversed() {
            body = "for \(binder(binding.binder)) in \(try authoredDomain(binding, of: action, loaded: "state").values) {\n\(body)\n}"
        }
        return assertionFunction(function, configurationParameters: configurationParameters, body: body + "\nreturn true")
    }

    private func assertionFunction(_ function: String, configurationParameters: String, body: String) -> String {
        """
        private static func \(function)(in state: Self\(configurationParameters), \
        reading query: SwiftTLA._AuthoredCursor.Query) throws -> \(nativeBoolType) {
            \(body)
        }
        """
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

    private func localTurnName(_ turn: SwiftTLACheckedModel.Model.Process.Plan.Turn) -> String {
        let name = Name.unescaped(turn.name)
        return model.surface.targetBinding && !turn.isImplicit ? Gate.Record.stepAccess(name) : name
    }

    /// The call of `turn`'s method on `receiver`: the author's step, or the entry the gate wrote to call it with the
    /// author's argument text. A static process's entry is static and takes the model `inout`.
    private func turnInvocation(_ turn: SwiftTLACheckedModel.Model.Process.Plan.Turn, on receiver: String, _ inputs: String) -> String {
        guard let entry = turn.entry else { return "\(receiver).`\(localTurnName(turn))`(\(inputs))" }
        guard entry.isStatic else { return "\(receiver).`\(entry.name)`(\(inputs))" }
        return "\(positionOwner).`\(entry.name)`(&\(receiver), \(inputs))"
    }

    /// The author's method of turn `place`, called on the current candidate with the turn's arguments.
    func turnCall(turn place: MacroCompilation.ProcessTurn, binding: BinderID?, result: String) throws -> String {
        guard let plan = authoredProcesses[place.process].plan else { throw unsupported("a turn outside a process") }
        let turn = plan.turns[place.index]
        let arguments = try turnArguments(turn, slots: try processSlots(plan), binding: binding, services: "nil") { try stateValue($0) }
        let step = turnInvocation(turn, on: "_attempt", Self.attemptArguments(arguments))
        return runsAsStep(turn) ? "try SwiftTLA._authoredStep(\(step))" : "\(result) = try SwiftTLA._authoredResult(\(step))"
    }

    /// The gate has already followed the procedure calls and assigned every
    /// step to its position. Call the original method once for each choice and
    /// use its actual return to continue from this snapshot.
    func checkedTurn(
        _ call: SwiftTLACheckedModel.Model.Process.Plan.Turn, process ordinal: Int,
        binding: BinderID?, here location: ControlLocationID, receiving: Bool = false, on receiver: String = "_attempt",
        storage: [VariableID: String]? = nil, services: String, choices: String = "_choices", assertions: String = "_assertions",
        kept: inout [VariableID: String]
    ) throws -> CheckedTurn {
        let process = authoredProcesses[ordinal]
        guard let plan = process.plan else { throw unsupported("a process turn with no checked call") }
        let here = "_ControlLocation.location\(location.ordinal)"
        var returnsToEntry = false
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
                    let next = try checkedDestination(value, process: ordinal)
                    if next == location { returnsToEntry = true }
                    return "_to = _ControlLocation.location\(next.ordinal)"
                case .branch(let test, let yes, let no, _):
                    return "if \(try read(test)) {\n\(try move(yes))\n} else {\n\(try move(no))\n}"
                default: throw unsupported("a process continuation")
                }
            }.joined(separator: "\n")
        }
        var invoke = ""
        if !receiving {
            let arguments = try turnArguments(call, slots: slots, binding: binding, services: services, read: initial)
            let inputs = Self.attemptArguments(arguments, choices: choices, assertions: assertions)
            invoke = turnInvocation(call, on: receiver, inputs)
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
                    \(storage == nil ? "_cursor" : "_choices")?.refusals?.record("The process is waiting for an answer")
                    return \(storage == nil ? "()" : "false")
                }

                """ + opening
        }
        return CheckedTurn(entry: opening, call: method, destination: destination + body, pends: progresses,
                           canStay: returnsToEntry || progresses || (call.call != nil && !receiving))
    }

    /// Delivery transfers only the checked return value and continuation. The
    /// following authored region is reached by the ordinary inside-step schedule.
    func processReceivingDeclarations() throws -> [DeclSyntax] {
        // Only a model with one process awaits a linked member.
        guard let authored = model.surface.authoredStruct, authored.processes.count == 1, let process = authored.processes.first,
              let plan = process.plan, let waitingName = plan.waitingStorageName else { return [] }
        guard let waiting = program.layout.variables.first(where: {
                  $0.declaration.name == waitingName
              }) else { throw unsupported("a linked process without its continuation storage") }
        guard let fields = keptFields() else {
            throw unsupported("a linked process without its held continuation")
        }
        var storage = Dictionary(uniqueKeysWithValues: fields.map { ($0.variable, "_model." + localPath + $0.property) })
        for (field, name) in stateMemberNames { storage[field] = try nativeStateValue(field, from: "_model." + name) }
        guard let waitingValue = storage[waiting.id] else { throw unsupported("a missing linked wait field") }
        let suffix = positionSuffix(of: 0)
        var cases: [String] = []
        for (index, turn) in plan.turns.enumerated() {
            guard let invocation = turn.call else { continue }
            guard model.processTurnActions[0].indices.contains(index),
                  let reply = authored.linkedReplies[turn.name] else {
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
            let here = try location(ofTurn: .init(process: 0, index: index))
            let position = "_model._swiftTLAPosition" + suffix + (binding.map { "[\(binder($0))]" } ?? "")
            let waitingKey = try processKey(binding, for: waiting.id)
            let pending = waitingKey.map { "(try SwiftTLA._nativeFunctionValue(at: \($0), in: \(waitingValue)))" } ?? waitingValue
            var kept: [VariableID: String] = [:]
            if let slots = process.procedureSlots {
                kept = try procedureVariables(slots, process: 0, destination: "_to", binding: binding, storage: storage)
            }
            let decision = try checkedTurn(turn, process: 0, binding: binding, here: here, receiving: true,
                                           storage: storage, services: "nil", kept: &kept)
            let updates = fields.compactMap { field in
                kept[field.variable].map { ("_model." + localPath + field.property, $0) }
            }
            let targets = ([position] + updates.map { $0.0 }).joined(separator: ", ")
            let values = (["\(positionOwner)._authoredPosition\(suffix)(_to)"] + updates.map { $0.1 }).joined(separator: ", ")
            cases.append("""
            case \(index):
                \(family)
                guard address.service == \(String(reflecting: invocation.role)),
                      address.operation == \(reply.receiver)._LinkedOperation_\(reply.method),
                      let _reply = response as? \(reply.receiver).StepReply, case .`\(reply.method)`(let _received) = _reply,
                      \(position) == \(positionOwner)._authoredPosition\(suffix)(_ControlLocation.location\(here.ordinal)), \(pending)
                else { throw SwiftTLA.TransitionEffectError.invalidRequest }
                \(decision.destination)
                (\(targets)) = (\(values))
            """)
        }
        return try nativeDeclarations("""
        fileprivate static func _heldReceiving(_ response: any Swift.Sendable,
            address: SwiftTLA.LinkedReturnAddress, on _model: inout \(model.typeName)) throws {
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
