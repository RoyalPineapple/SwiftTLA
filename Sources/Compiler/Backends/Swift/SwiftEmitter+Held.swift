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

    /// The field walk and machine reconstruction must agree about exactly
    /// which control fields live on the struct. Procedure stacks stay on the machine.
    func heldControl(_ field: CompiledVariableLayout, on value: String, arriving: Bool = false) -> String? {
        if field.declaration.origin == .compiler && field.declaration.name == TransitionEffectCall.root {
            guard model.effectsType != nil else { return "[SwiftTLA.TransitionEffectObservation]()" }
            return arriving ? "\(value)._swiftTLAArriving ?? []" : "SwiftTLA._heldOutputs(\(value)._swiftTLAOutputs)"
        }
        if authoredProcesses.count == 1, field.id == counter(of: 0)?.id, locatesPosition {
            return "Self._authoredLocation(\(value)._swiftTLAPosition)"
        }
        return keptFields()?.first(where: { $0.variable == field.id }).map { "\(value).\($0.property)" }
    }

    /// A value the one process keeps between its turns (`let n = try await pick()`, a loop counter), stored in the
    /// author's struct beside its position, `_swiftTLAKept_<name>`, in the machine's own representation. A machine
    /// loaded from the struct takes it from there, and one stored into the struct puts it there, so a model held by
    /// another, whose machine is only a template, keeps it between steps; and a turn taken on the struct in place
    /// reads its arguments from it and keeps its result in it.
    struct KeptField {
        let field: FieldID
        let variable: VariableID
        let property: String
        let type: String
        let start: String
    }

    /// The kept values of the one process, when the struct stores them all: nil for a model with several processes or
    /// a family, whose kept values stay in the machine. Empty when it keeps none. A process that awaits a linked member
    /// keeps whether it waits for the answer, as `_swiftTLAWaiting`.
    func keptFields() -> [KeptField]? {
        guard model.surface.authoredStruct != nil, let process = authoredProcesses.first, authoredProcesses.count == 1,
              process.family == nil, let plan = process.plan, plan.forwarded.isEmpty, !plan.storesFrames,
              // `locatesPosition` makes `storesPositionFromStruct` true; it is asked here directly, because the turns
              // `storesPositionFromStruct` asks about read their arguments from these values.
              locatesPosition
        else { return nil }
        var fields: [KeptField] = []
        for local in plan.locals {
            guard let variable = program.layout.variables.first(where: { $0.declaration.name == local.storageName }),
                  let compiled = program.variableTypes[variable.id], let type = try? swiftType(compiled) else { return nil }
            let start: String
            if let lower = local.start { start = String(lower) } else if case .array = compiled { start = "[]" } else { return nil }
            fields.append(.init(field: local.field, variable: variable.id, property: "_swiftTLAKept_" + local.name,
                type: type, start: start))
        }
        if let waiting = plan.waiting {
            guard let name = plan.waitingStorageName,
                  let variable = program.layout.variables.first(where: { $0.declaration.name == name }) else { return nil }
            fields.append(.init(field: waiting, variable: variable.id, property: "_swiftTLAWaiting",
                type: "SwiftTLA.TLAValue.BooleanLiteralType", start: "false"))
        }
        return fields
    }

    /// The struct's stored kept values (`keptFields`).
    func keptDeclarations() -> String {
        (keptFields() ?? []).map { "var \($0.property): \($0.type) = \($0.start)" }.joined(separator: "\n")
    }

    /// Whether each place the one process can stand at is one case of its `Position`, so the struct says where it stands.
    var locatesPosition: Bool {
        guard let process = authoredProcesses.first, authoredProcesses.count == 1, process.family == nil,
              let positions = try? process.turns.indices.map({ index in
                  (try location(ofTurn: .init(process: 0, index: index)).ordinal, process.turns[index].name)
              }) else { return false }
        let all = positions + (model.finishedLocations[0].map { [($0.id.ordinal, "finished")] } ?? [])
        return Set(all.map(\.1)).count == all.count
    }

    /// Whether a member's machine stored from its struct (`_systemStored`) takes where its process stands from the
    /// struct's `position` (`_authoredLocation`): when turns run on the struct, which move it, or whenever the struct
    /// tells every place apart. The holder's machine for the member is only a template, so its own position can be stale.
    func storesPositionFromStruct() throws -> Bool {
        try !authoredTurnSource().isEmpty || locatesPosition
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
            var step = take
            // It asks before its first write (`inPlaceSteps`), so the struct it asks about holds the state it started in.
            if asksEnabledness(action.compiledAction) {
                step = "try SwiftTLA._withAuthoredEnablednessInPlace({ (_action: Action, _start: \(model.typeName)) in "
                    + "try _heldMachine(_start).isEnabled(_action) }) { \(step) }"
            }
            return "if case .\(action.swiftIdentifier)\(pattern) = _input {\n\(step)\nreturn true\n}"
        }
    }

    func heldSource(fields: String, stored: String, turns: Int, inPlace: Bool) -> String {
        let flag = nativeBoolType
        let type = model.typeName
        // The struct's configuration passed `Configuration`'s checks when the model started, so they cannot fail here.
        // An authored configuration's initializer throws only when it has checks.
        let checks = model.authoredHeader?.configuration == nil || !model.constrainedConfigurationFields.isEmpty
        let configuration = program.layout.parameters.isEmpty ? "" : ", configuration: \(checks ? "try! " : "")Configuration("
            + program.layout.parameters.map { "\($0.reference.name): _model.`\($0.reference.name)`" }.joined(separator: ", ") + ")"
        let numbers = turns == 0 ? "[]" : "Array(1...\(turns))"
        let fast = inPlace ? """
            do {
                if let _ran = try _authoredTurn(_turn, on: &_model) { return _ran }
            } catch {
                return false
            }
            """ : ""
        // A model with no inside steps or no inputs takes none: the slow path would never run.
        let take = turns == 0 ? "false" : """
            \(fast)
            return _heldStep(&_model, moving: true) { try $0._systemInsideSteps(_turn).map { ($0.member, $0.requests) } }
            """
        // An `Action` with no case is never passed, and the body of a function taking one is empty.
        let modeled = Set(model.api.actions.map(\.swiftIdentifier))
        let uninhabited = !model.surface.actionCases.values.contains { !modeled.contains($0.identifier) }
        // An inside step named as an input is refused the other way, which says why (`inputGuard`).
        let admits = model.inputActions.count == model.api.actions.count ? "" : "guard _isInput(_input) else { return false }\n"
        let slowApply = "_heldStep(&_model) { try $0._systemSteps(for: _input) }"
        let admitsDirect = "guard _admitted || _admits(_input, on: _model) else { return false }\n"
        let apply: String
        if model.api.actions.isEmpty {
            apply = uninhabited ? "" : "false"
        } else if model.surface.emitsValueStep, model.authoredHeader?.awaitsServices != true {
            let authored = model.surface.authoredStruct
            let eligible = (authored?.inPlaceSteps ?? []).union(authored?.pickingSteps ?? [])
            let direct = model.inputActions.filter { eligible.contains($0.method.name) }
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
            apply = admits + (direct.isEmpty ? "return " + slowApply : admitsDirect + """
                let _ran = SwiftTLA._stepInPlace { () throws -> SwiftTLA.TLAValue.BooleanLiteralType? in
                    \(direct.joined(separator: "\n"))
                    return nil
                }
                if let _ran { return _ran }
                return \(slowApply)
                """)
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
            public static func _heldTake(_ _turn: SwiftTLA.TLAValue.IntegerLiteralType, on _model: inout \(type))
                -> SwiftTLA.TLAValue.BooleanLiteralType {
                \(take)
            }
            @_documentation(visibility: internal)
            public static func _heldApply(_ _input: Action, on _model: inout \(type), admitted _admitted: \(flag) = false) -> \(flag) {
                \(apply)
            }
            private static func _heldStep(
                _ _model: inout \(type),
                moving: SwiftTLA.TLAValue.BooleanLiteralType = false,
                _ _steps: (Self) throws -> [(member: Self, requests: [SwiftTLA.TransitionEffectObservation])]
            ) -> SwiftTLA.TLAValue.BooleanLiteralType {
                let _here = _heldMachine(_model)
                // A turn that changes nothing and says nothing is no step, so a turn takes only its moves.
                guard let _found = try? _steps(_here) else { return false }
                let _outcomes = !moving ? _found : _found.filter {
                    SwiftTLA._isMove(changed: $0.member.snapshot != _here.snapshot, said: !$0.requests.isEmpty)
                }
                guard !_outcomes.isEmpty, let _pick = SwiftTLA._heldPick(below: _outcomes.count) else { return false }
                let _step = _outcomes[_pick]
                guard \(model.effectsType == nil && members.isEmpty ? "let" : "var") _next = try? _step.member._systemModel()
                else { return false }
                \(keeps)\(says)
                _model = _next
                return true
            }
            """
    }
}
