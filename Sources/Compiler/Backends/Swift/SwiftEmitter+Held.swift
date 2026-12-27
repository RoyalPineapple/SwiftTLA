import SwiftTLA
import SwiftTLACheckedModel

extension SwiftEmitter {
    /// The model's entries for the one model protocol (`_LinkedModel`, which the macro writes from them): each inside
    /// step and each input taken on the author's struct. A turn that runs in place (`_authoredTurn`) is the author's method called on the struct; any other step
    /// is taken on a machine stored from the struct, whose result is loaded back with what the step said in the
    /// struct's outbox.
    /// The fields outside State of the machine stored from the author's struct `_model`, or nil when the struct does not
    /// hold them all: where the one process stands, from its `Position` (`_authoredLocation`), and the requests of the
    /// last step, which a step on the struct leaves empty.
    /// With `arriving`, the requests are the ones the struct was loaded with, for a run that took no step.
    func heldStored(arriving: Bool = false) -> String? {
        var stored = ""
        for field in program.layout.variables where stateMemberNames[field.id] == nil {
            guard let value = heldControl(field, on: "_model", arriving: arriving) else { return nil }
            stored += ", \(variable(field.id)): \(value)"
        }
        return stored
    }

    /// Read control fields for execution, identity and projection from the same storage.
    func heldControl(_ field: CompiledVariableLayout, on value: String, arriving: Bool = false) -> String? {
        if field.declaration.origin == .compiler && field.declaration.name == TransitionEffectCall.root {
            guard model.effectsType != nil else { return "[SwiftTLA.TransitionEffectObservation]()" }
            return arriving ? "\(value)._swiftTLAArriving ?? []" : "SwiftTLA._heldOutputs(\(value)._swiftTLAOutputs)"
        }
        if let ordinal = authoredProcesses.indices.first(where: { field.id == counter(of: $0)?.id }), locatesPosition {
            let suffix = positionSuffix(of: ordinal)
            let place = "\(value)._swiftTLAPosition\(suffix)"
            return authoredProcesses[ordinal].family == nil ? "Self._authoredLocation\(suffix)(\(place))"
                : "Self._storedPositions\(suffix)(\(place))"
        }
        return keptFields()?.first(where: { $0.variable == field.id }).map { "\(value).\($0.property)" }
    }

    /// A value the one process keeps between its turns (`let n = try await pick()`, a loop counter), stored in the
    /// author's struct beside its position, `_swiftTLAKept_<name>`, in the machine's own representation. A machine
    /// loaded from the struct takes it from there, and one stored into the struct puts it there, so a model held by
    /// another, whose machine is only a template, keeps it between steps; and a turn taken on the struct in place
    /// reads its arguments from it and keeps its result in it.
    struct KeptField {
        let field: FieldID?
        let variable: VariableID
        let property: String
        let type: String
        /// One member's initial value. The map itself starts empty until the population is bound.
        let start: String
        let indexed: Bool
    }

    /// Each process has separate storage. A family indexes a saved local by the same member
    /// as the position. A forwarded read already lives in a state field.
    func keptFields() -> [KeptField]? {
        guard model.surface.authoredStruct != nil, locatesPosition else { return nil }
        var result: [KeptField] = []
        for ordinal in authoredProcesses.indices {
            guard let fields = keptFields(for: ordinal) else { return nil }
            result += fields
        }
        return result
    }

    private func keptFields(for ordinal: Int) -> [KeptField]? {
        let process = authoredProcesses[ordinal]
        guard let plan = process.plan else { return nil }
        let suffix = positionSuffix(of: ordinal)
        var fields: [KeptField] = []
        for local in plan.locals {
            guard let variable = program.layout.variables.first(where: { $0.declaration.name == local.storageName }),
                  let compiled = program.variableTypes[variable.id], let type = try? swiftType(compiled) else { return nil }
            let start: String
            if let lower = local.start {
                start = String(lower)
            } else {
                switch compiled {
                case .array, .dictionary(_, .array): start = "[]"
                default: return nil
                }
            }
            fields.append(.init(field: local.field, variable: variable.id, property: "_swiftTLAKept" + suffix + "_" + local.name,
                type: type, start: start, indexed: process.family != nil))
        }
        if let waiting = plan.waiting {
            guard let name = plan.waitingStorageName,
                  let variable = program.layout.variables.first(where: { $0.declaration.name == name }) else { return nil }
            fields.append(.init(field: waiting, variable: variable.id, property: "_swiftTLAWaiting",
                type: "SwiftTLA.TLAValue.BooleanLiteralType", start: "false", indexed: false))
        }
        // A stack and its argument slots are compiler fields, not source locals.
        // Store their native values so equality, export and resumption see the same continuation.
        if let slots = process.procedureSlots {
            for variable in program.layout.variables {
                let stack = variable.declaration.origin == .procedureStack
                let slot = variable.declaration.origin == .compiler ? slots[variable.declaration.name] : nil
                guard stack || slot != nil else { continue }
                guard let compiled = program.variableTypes[variable.id] else { return nil }
                // The family stores one stack and one set of arguments per process.
                // The snapshot loader fills the maps over the same domain as the counter.
                let key: String?, value: CompiledValueType
                if process.family != nil {
                    guard case .dictionary(let domain, let element) = compiled,
                          let native = try? swiftType(domain) else { return nil }
                    key = native
                    value = element
                } else {
                    key = nil
                    value = compiled
                }
                let property: String, type: String, initial: String
                if stack {
                    guard case .array(let frame) = value, let record = try? swiftType(frame) else { return nil }
                    property = "_swiftTLAStack"
                    type = "[\(model.machineName).\(record)]"
                    initial = "[]"
                } else {
                    guard let slot, let native = try? swiftType(value) else { return nil }
                    property = "_swiftTLAArgument\(slot)"
                    type = native
                    guard let zero = try? procedureSlot(slot, in: [], type: value, member: nil) else { return nil }
                    initial = zero
                }
                fields.append(.init(field: nil, variable: variable.id, property: property,
                    type: key.map { "[\($0): \(type)]" } ?? type, start: initial, indexed: key != nil))
            }
        }
        return fields
    }

    /// The struct's stored kept values (`keptFields`).
    func keptDeclarations() -> String {
        var fields = (keptFields() ?? []).map { "var \($0.property): \($0.type) = \($0.indexed ? "[:]" : $0.start)" }
        if startsOwnedFamilies {
            fields.append("""
                // A loaded population can be empty. Only a value made by the author still needs its members bound.
                var _swiftTLAFamiliesStarted: SwiftTLA.TLAValue.BooleanLiteralType = false
                @_documentation(visibility: internal)
                public mutating func _swiftTLAStartCopy() {
                    if !_swiftTLAFamiliesStarted { \(model.machineName)._startFamilies(&self) }
                }
                @_documentation(visibility: internal)
                public static func _swiftTLAStartCopies(_ _copies: inout [SwiftTLA.MemberID<Self>: Self]) {
                    for _index in _copies.indices { _copies.values[_index]._swiftTLAStartCopy() }
                }
                """)
        }
        return fields.joined(separator: "\n")
    }

    var startsOwnedFamilies: Bool { model.isSystemMember && hasTurnBindings && usesCheckedHeldTurns }

    /// Bind one newly installed copy, using its own settings and the same member keys as a checked turn.
    private func familyStartSource() throws -> String {
        var loops: [String] = []
        for (ordinal, process) in authoredProcesses.enumerated() where process.family != nil {
            guard let plan = process.plan, let action = model.processTurnActions[ordinal].first,
                  let binding = program[action.compiledAction].bindings.first, let fields = keptFields(for: ordinal)
            else { throw unsupported("a process family without a checked domain") }
            let values = try authoredDomain(binding, of: program[action.compiledAction], loaded: "_model").values
            let member = binder(binding.binder)
            let entry = plan.entry.map { process.positions.cases[$0].name } ?? "finished"
            let writes = try fields.map { field in
                guard let key = try processKey(binding.binder, for: field.variable) else {
                    throw unsupported("a saved process field without its family key")
                }
                return "_model.\(field.property)[\(key)] = \(field.start)"
            }
            loops.append("""
                for \(member) in \(values) {
                    _model._swiftTLAPosition\(positionSuffix(of: ordinal))[\(member)] = .\(entry)
                    \(writes.joined(separator: "\n"))
                }
                """)
        }
        return """
            fileprivate static func _startFamilies(_ _model: inout \(model.typeName)) {
                \(loops.joined(separator: "\n"))
                _model._swiftTLAFamiliesStarted = true
            }
            """
    }

    var hasTurnBindings: Bool { authoredProcesses.contains { $0.family != nil } }

    var hasHeldFrame: Bool {
        authoredProcesses.count > 1 || hasTurnBindings || authoredProcesses.first?.plan?.storesFrames == true
    }

    /// Calls awaiting a reply have a separate receive step.
    var usesCheckedHeldTurns: Bool {
        guard !authoredProcesses.isEmpty, authoredProcesses.allSatisfy({ $0.plan?.waiting == nil }) else { return false }
        if !hasHeldFrame {
            // A saved local, conditional return or enabledness query needs the checked call even without a stack.
            guard let plan = authoredProcesses[0].plan,
                  !plan.locals.isEmpty || plan.turns.contains(where: {
                      $0.resultKind.mayPend || $0.resultKind == .optional || $0.asksEnabledness
                  }),
                  let authored = model.surface.authoredStruct else { return false }
            let eligible = authored.inPlaceSteps.union(authored.pickingSteps)
            guard model.insideTurnActions.allSatisfy({ action in
                guard let method = authoredMethod(of: action.compiledAction) else { return false }
                return eligible.contains(method.name)
                    && (!asksEnabledness(action.compiledAction) || model.surface.emitsValueStep)
            }) else { return false }
        }
        return keptFields() != nil
    }

    /// Reuse the checked call, saved reads and destination of the native step.
    /// Action bindings select the same member's counter and locals.
    func checkedHeldTurnCases() throws -> [String]? {
        guard usesCheckedHeldTurns, let fields = keptFields() else { return nil }
        var storage = Dictionary(uniqueKeysWithValues: fields.map { ($0.variable, "_model." + $0.property) })
        for (field, name) in stateMemberNames { storage[field] = try nativeStateValue(field, from: "_model." + name) }
        return try model.insideTurnActions.enumerated().map { index, action in
            guard let place = authoredMethod(of: action.compiledAction)?.turn,
                  let plan = authoredProcesses[place.process].plan else { throw unsupported("a site without a process") }
            let process = authoredProcesses[place.process]
            let turn = plan.turns[place.index]
            let suffix = positionSuffix(of: place.process)
            let slot = "_model._swiftTLAPosition" + suffix
            let location = try location(ofTurn: place)
            let here = "_ControlLocation.location\(location.ordinal)"
            let binding = action.bindings.first?.binder
            let key = binding.map { "[\(binder($0))]" } ?? ""
            let bind = binding.map { "(\(action.bindings[0].argumentPrefix)let \(binder($0)))" } ?? ""
            let pattern = hasTurnBindings ? ".\(action.swiftIdentifier)" + bind : String(index + 1)
            var writes: [VariableID: String] = [:]
            if let slots = process.procedureSlots {
                writes = try procedureVariables(slots, process: place.process, destination: "_to", binding: binding, storage: storage)
            }
            let step = try checkedTurn(turn, process: place.process, binding: binding, here: here,
                on: "_model", storage: storage, kept: &writes)
            let save = fields.compactMap { field in
                writes[field.variable].map { "_model.\(field.property) = \($0)" }
            }.joined(separator: "\n")
            // Compare the actual continuation as well as the visible fields on self-loops.
            let holder = model.surface.hasHolderKey
            let identity = "SwiftTLA._HeldKey<\(holder ? model.typeName : "Self")>(_model)"
            let effects = holder ? "_model._said.count + SwiftTLA._LinkedHolding.sentCount"
                : model.effectsType == nil ? nil : "_model._swiftTLAOutputs._said.count"
            let reported = effects.map { "let _count = \($0)\n" } ?? ""
            let said = effects.map { " || _count != \($0)" } ?? ""
            return """
            case \(pattern):
                guard \(slot)\(key) == Self._authoredPosition\(suffix)(\(here)) else { return false }
                let _before = \(identity)
                \(reported)return try SwiftTLA._pickInPlace {
                    \(step.entry)
                    \(heldCall(step.call, action: action.compiledAction))
                    \(step.destination)
                    \(slot)\(key) = Self._authoredPosition\(suffix)(_to)
                    \(save)
                    guard _includeStutters || _before != \(identity)\(said) else {
                        throw SwiftTLA.Refusal(reason: "The turn changes nothing.")
                    }
                    return true
                }
            """
        }
    }

    /// Keep a typed action for the family identifier. All bindings of one process
    /// turn have one scheduling site, including when its population is empty.
    func familyTurnSource() throws -> String {
        guard hasTurnBindings, usesCheckedHeldTurns else { return "" }
        let visits = try model.insideTurnActions.enumerated().map { index, action in
            let step = program[action.compiledAction]
            let name = action.swiftIdentifier
            let site = index + 1
            guard let input = action.bindings.first, let binding = step.bindings.first else {
                return "_turns.append(.init(site: \(site), action: .\(name)))"
            }
            let values = try authoredDomain(binding, of: step, loaded: "_model").values
            return """
                for _id in \(values) {
                    _turns.append(.init(site: \(site), action: .\(name)(\(input.argumentPrefix)_id)))
                }
                """
        }
        return """
            @_documentation(visibility: internal)
            public static func _boundTurns(on _model: \(model.typeName)) -> [SwiftTLA._BoundTurn<Action>] {
                var _turns: [SwiftTLA._BoundTurn<Action>] = []
                \(visits.joined(separator: "\n"))
                return _turns
            }
            \(model.isSystemMember ? try familyStartSource() : "")
            """
    }

    /// Whether each place the one process can stand at is one case of its `Position`, so the struct says where it stands.
    var locatesPosition: Bool {
        guard !authoredProcesses.isEmpty else { return false }
        return authoredProcesses.enumerated().allSatisfy { ordinal, process in
            guard let positions = try? process.turns.indices.map({ index in
                (try location(ofTurn: .init(process: ordinal, index: index)).ordinal, process.turns[index].name)
            }) else { return false }
            let all = positions + (model.finishedLocations[ordinal].map { [($0.id.ordinal, "finished")] } ?? [])
            return Set(all.map(\.1)).count == all.count
        }
    }

    /// The gate requires every query before the first write. The existing enabledness
    /// operation sees the turn's entry state, including the saved process position.
    private func heldCall(_ body: String, action: SwiftTLA.ActionID) -> String {
        guard asksEnabledness(action) else { return body }
        return "try SwiftTLA._withAuthoredEnablednessInPlace({ (_action: Action, _start: \(model.typeName)) in "
            + "try _heldMachine(_start).isEnabled(_action) }) { \(body) }"
    }

    /// The cases of `_heldApply` that call the author's action once on the struct, in place: actions whose every
    /// refusal comes before their first write (`inPlaceSteps`, and `pickingSteps` through `_pickInPlace`) and that ask
    /// no service. Each returns true; a refusal is false (`_stepInPlace`). Any other input takes a step on a machine.
    func inPlaceInputs() -> [String] {
        let inPlace = model.surface.authoredStruct?.inPlaceSteps ?? []
        let picking = model.surface.authoredStruct?.pickingSteps ?? []
        guard !inPlace.isEmpty || !picking.isEmpty, model.authoredHeader?.awaitsServices != true else { return [] }
        return model.api.actions.compactMap { action -> String? in
            guard let method = authoredMethod(of: action.compiledAction), method.turn == nil,
                  inPlace.contains(method.name) || picking.contains(method.name) else { return nil }
            let values = action.bindings.indices.map { "_\($0)" }
            let pattern = values.isEmpty ? "" : "(" + values.map { "let " + $0 }.joined(separator: ", ") + ")"
            let arguments = zip(method.labels, values).map { label, value in label.map { "\($0): \(value)" } ?? value }
            let invoke = "_model.`\(method.name)`(\(arguments.joined(separator: ", ")))"
            let call = returnsValue(method.name) ? "_ = try SwiftTLA._authoredResult(\(invoke))" : "try SwiftTLA._authoredStep(\(invoke))"
            let take = inPlace.contains(method.name) ? call
                : "try SwiftTLA._pickInPlace({ \(call) })"
            let step = heldCall(take, action: action.compiledAction)
            return "if case .\(action.swiftIdentifier)\(pattern) = _input {\n\(step)\nreturn true\n}"
        }
    }

    func heldSource(fields: String, stored: String, turns: Int, inPlace: Bool, complete: Bool) -> String {
        let flag = nativeBoolType
        let type = model.typeName
        // The struct's configuration passed `Configuration`'s checks when the model started, so they cannot fail here.
        // An authored configuration's initializer throws only when it has checks.
        let checks = model.authoredHeader?.configuration == nil || !model.constrainedConfigurationFields.isEmpty
        let configuration = program.layout.parameters.isEmpty ? "" : ", configuration: \(checks ? "try! " : "")Configuration("
            + program.layout.parameters.map { "\($0.reference.name): _model.`\($0.reference.name)`" }.joined(separator: ", ") + ")"
        let numbers = turns == 0 ? "[]" : ".init(1...\(turns))"
        let framed = inPlace && hasHeldFrame && usesCheckedHeldTurns
        let dispatch = hasTurnBindings ? "_turn.action" : "_turn"
        let take: String
        if turns == 0 {
            take = "false"
        } else {
            let call = "try _authoredTurn(\(dispatch), on: &_model, includeStutters: _includeStutters)"
            let direct = inPlace && !hasTurnBindings ? "if let _ran = \(call) { return _ran }" : ""
            let body = complete ? "return \(call) == true" : """
                \(direct)
                return try _heldStep(&_model, moving: !_includeStutters) { try $0._systemInsideSteps(_turn).map { ($0.member, $0.requests) } }
                """
            take = """
                do {
                    \(body)
                } catch is SwiftTLA.Refusal {
                    return false
                }
                """
        }
        // An `Action` with no case is never passed, and the body of a function taking one is empty.
        let modeled = Set(model.api.actions.map(\.swiftIdentifier))
        let uninhabited = !model.surface.actionCases.values.contains { !modeled.contains($0.identifier) }
        // An inside step named as an input is refused the other way, which says why (`inputGuard`).
        let admits = model.inputActions.count == model.api.actions.count ? "" : "guard _isInput(_input) else { return false }\n"
        let slowApply = "SwiftTLA._stepInPlace { try _heldStep(&_model) { try $0._systemSteps(for: _input) } } == true"
        let admitsDirect = "guard _admitted || _admits(_input, on: _model) else { return false }\n"
        let apply: String
        var needsCopy = turns > 0 && !complete
        if model.api.actions.isEmpty {
            apply = uninhabited ? "" : "false"
        } else if model.inputActions.isEmpty {
            apply = "false"
        } else if model.surface.emitsValueStep, model.authoredHeader?.awaitsServices != true {
            let authored = model.surface.authoredStruct
            let eligible = (authored?.inPlaceSteps ?? []).union(authored?.pickingSteps ?? [])
            let direct = model.inputActions.filter { framed || eligible.contains($0.method.name) }
            needsCopy = needsCopy || direct.count != model.inputActions.count
            let route = direct.count == model.inputActions.count ? "" : admits + """
                switch _input {
                case \(direct.map { "." + $0.action.swiftIdentifier }.joined(separator: ", ")): break
                default: return \(slowApply)
                }

                """
            apply = direct.isEmpty ? admits + "return " + slowApply : route + admitsDirect + """
                guard let _request = \(type)._stepInput(_input) else { return false }
                return SwiftTLA._stepInPlace {
                    _ = try _model.step(_request)
                    return true
                } == true
                """
        } else {
            let direct = inPlaceInputs()
            let coversInputs = direct.count == model.inputActions.count
            needsCopy = needsCopy || !coversInputs
            if direct.isEmpty {
                apply = admits + "return " + slowApply
            } else {
                let fallback = coversInputs ? "false" : slowApply
                apply = admits + admitsDirect + """
                    let _ran = SwiftTLA._stepInPlace { () throws -> SwiftTLA.TLAValue.BooleanLiteralType? in
                        \(direct.joined(separator: "\n"))
                        return nil
                    }
                    if let _ran { return _ran }
                    return \(fallback)
                    """
            }
        }
        // A message sent through a door, or a request the process awaits, goes to whoever runs the step.
        var says = """
            for _request in _step.requests { _ = SwiftTLA._recordDoorMessage(_request) }
            """
        if let effects = model.effectsType {
            says = """
                for _request in _step.requests where !SwiftTLA._recordDoorMessage(_request) {
                    guard let _output = try? \(effects)._output(_request) else { return false }
                    _next._swiftTLAOutputs._said.append(_output)
                }
                """
        }
        // The own part's machine does not hold the owned members, so the struct it loads has them at their start.
        let members = model.surface.ownedMembers.map { "_next.`\($0)` = _model.`\($0)`\n" }.joined()
        let keeps = (model.effectsType == nil ? "" : "_next._swiftTLAOutputs = _model._swiftTLAOutputs\n") + members
        // The run loop drives the struct through the one model protocol (`_runOnModel`), a model that awaits a service
        // too: its turns read their answers from the run's `ServiceCalls`. The struct a run loads asks the app's gateway
        // for its requests answered in place, which the run carries too.
        let loaded = model.authoredHeader?.servicesAnswerInPlace == true ? """
            try { () throws -> \(type) in
                var _model = try _systemModel()
                if let _gateway = SwiftTLA._inPlaceGateway((any \(type).Services).self) { _model._swiftTLAConnect(_gateway) }
                return _model
            }()
            """ : "try _systemModel()"
        // While the run holds the struct, the machine keeps an empty value in place of each collection, so the struct holds
        // their buffers alone and a step changes them where they are; the run stores the struct back on every way out.
        let empties = model.api.variables.compactMap { field in
            model.surface.authoredStruct?.emptyValues[field.argumentLabel].map { "_released.\(field.swiftIdentifier) = \($0)\n" }
        }
        let release = empties.isEmpty ? "" : "var _released = _loaded\n" + empties.joined() + "self = Self._heldMachine(_released)\n"
        // A run that takes no step leaves the machine as it was, with the requests the struct was loaded with.
        let arriving = model.effectsType == nil || model.api.actions.isEmpty ? nil : heldStored(arriving: true)
        let unmoved = arriving == nil ? "" : "unmoved: { Self._heldUnmoved($0) }, "
        let unmovedSource = arriving == nil ? "" : """
            private static func _heldUnmoved(_ _model: \(type)) -> Self {
                Self(execution: Snapshot(state: State(\(fields))\(arriving ?? ""))\(configuration))
            }
            """
        let running = model.api.actions.isEmpty ? "" : """
            @_documentation(visibility: internal)
            public mutating func _liveRunOnModel(_ _action: Action?, admitted _admitted: SwiftTLA.TLAValue.BooleanLiteralType = false,
                                                 everyStep _everyStep: SwiftTLA.TLAValue.BooleanLiteralType,
                                                 guarded _guarded: SwiftTLA.TLAValue.BooleanLiteralType,
                                                 committed _committed: inout SwiftTLA.TLAValue.IntegerLiteralType,
                                                 deliver _deliver: ([Output], Self) throws -> Void) throws -> SwiftTLA.TLAValue.BooleanLiteralType {
                let _loaded = \(loaded)
                \(release)return try SwiftTLA._runOnModel(&self, input: _action, admitted: _admitted, everyStep: _everyStep, guarded: _guarded,
                                         committed: &_committed, loaded: _loaded, store: { Self._heldMachine($0) },
                                         \(unmoved)deliver: _deliver)
            }
            """
        let copyStep = needsCopy ? """
            private static func _heldStep(
                _ _model: inout \(type),
                moving: SwiftTLA.TLAValue.BooleanLiteralType = false,
                _ _steps: (Self) throws -> [(member: Self, requests: [SwiftTLA.TransitionEffectObservation])]
            ) throws -> SwiftTLA.TLAValue.BooleanLiteralType {
                let _here = _heldMachine(_model)
                // A turn that changes nothing and says nothing is no step, so a turn takes only its moves.
                let _found = try _steps(_here)
                let _outcomes = !moving ? _found : _found.filter {
                    SwiftTLA._isMove(changed: $0.member.snapshot != _here.snapshot, said: !$0.requests.isEmpty)
                }
                guard !_outcomes.isEmpty, let _pick = SwiftTLA._heldPick(below: _outcomes.count) else { return false }
                let _step = _outcomes[_pick]
                \(model.effectsType == nil && members.isEmpty ? "let" : "var") _next = try _step.member._systemModel()
                \(keeps)\(says)
                _model = _next
                return true
            }
            """ : ""
        return """
            \(running)
            \(unmovedSource)
            @_documentation(visibility: internal)
            public static var _heldTurns: [SwiftTLA.TLAValue.IntegerLiteralType] { \(numbers) }
            @_documentation(visibility: internal)
            public static func _heldMachine(_ _model: \(type)) -> Self {
                Self(execution: Snapshot(state: State(\(fields))\(stored))\(configuration))
            }
            @_documentation(visibility: internal)
            public static func _heldTake(_ _turn: \(hasTurnBindings ? "SwiftTLA._BoundTurn<Action>" : nativeIntType), on _model: inout \(type),
                                   includeStutters _includeStutters: \(flag) = false)
                throws -> SwiftTLA.TLAValue.BooleanLiteralType {
                \(take)
            }
            @_documentation(visibility: internal)
            public static func _heldApply(_ _input: Action, on _model: inout \(type), admitted _admitted: \(flag) = false) -> \(flag) {
                \(apply)
            }
            \(copyStep)
            """
    }
}
