import SwiftTLA
import SwiftTLACheckedModel

extension SwiftEmitter {
    /// The model's entries for the one runtime (`_HeldMachine`): each inside step and each input taken on the author's
    /// struct. A turn that runs in place (`_authoredTurn`) is the author's method called on the struct; any other step
    /// is taken on a machine stored from the struct, whose result is loaded back with what the step said in the
    /// struct's outbox.
    /// The fields outside State of the machine stored from the author's struct `_model`, or nil when the struct does not
    /// hold them all: where the one process stands, from its `Position` (`_authoredLocation`), and the requests of the
    /// last step, which a step on the struct leaves empty.
    func heldStored() -> String? {
        let hidden = program.layout.variables.filter { stateMemberNames[$0.id] == nil }
        let counter = authoredProcesses.count == 1 ? counter(of: 0)?.id : nil
        var stored = ""
        for field in hidden {
            if field.declaration.origin == .compiler && field.declaration.name == TransitionEffectCall.root {
                // What the struct's last step said, as the check's state after that step holds it.
                stored += model.effectsType == nil ? ", \(variable(field.id)): []"
                    : ", \(variable(field.id)): SwiftTLA._heldOutputs(_model._swiftTLAOutputs)"
            } else if field.id == counter, locatesPosition {
                stored += ", \(variable(field.id)): Self._authoredLocation(_model._swiftTLAPosition)"
            } else if let kept = keptFields()?.first(where: { $0.variable == field.id }) {
                stored += ", \(variable(field.id)): _model.\(kept.property)"
            } else {
                return nil
            }
        }
        return stored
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
    /// refusal comes before their first write and that choose nothing (`inPlaceSteps`), ask no service and answer no
    /// caller. Each returns true; a refusal is false (`_stepInPlace`). Any other input takes a step on a machine.
    func inPlaceInputs() -> [String] {
        guard let inPlace = model.surface.authoredStruct?.inPlaceSteps, !inPlace.isEmpty,
              model.authoredHeader?.awaitsServices != true else { return [] }
        return model.api.actions.compactMap { action -> String? in
            guard let method = authoredMethod(of: action.compiledAction), method.turn == nil, inPlace.contains(method.name),
                  !returnsValue(method.name) else { return nil }
            let values = action.bindings.indices.map { "_\($0)" }
            let pattern = values.isEmpty ? "" : "(" + values.map { "let " + $0 }.joined(separator: ", ") + ")"
            let arguments = zip(method.labels, values).map { label, value in label.map { "\($0): \(value)" } ?? value }
            let admits = values.isEmpty ? "" : "guard _admits(_input, on: _model) else { return false }\n"
            var step = "try SwiftTLA._authoredStep(_model.`\(method.name)`(\(arguments.joined(separator: ", "))))"
            // It asks before its first write (`inPlaceSteps`), so the struct it asks about holds the state it started in.
            if asksEnabledness(action.compiledAction) {
                step = "try SwiftTLA._withAuthoredEnablednessInPlace({ (_action: Action, _start: \(model.typeName)) in "
                    + "try _heldMachine(_start).isEnabled(_action) }) { \(step) }"
            }
            return "if case .\(action.swiftIdentifier)\(pattern) = _input {\n" + admits + "\(step)\nreturn true\n}"
        }
    }

    func heldSource(fields: String, stored: String, turns: Int, inPlace: Bool) -> String {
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
            return _heldStep(&_model) { try $0._systemInsideSteps(_turn).map { ($0.member, $0.requests) } }
            """
        // An `Action` with no case is never passed, and the body of a function taking one is empty.
        let modeled = Set(model.api.actions.map(\.swiftIdentifier))
        let uninhabited = !model.surface.actionCases.values.contains { !modeled.contains($0.identifier) }
        // An inside step named as an input is refused the other way, which says why (`inputGuard`).
        let admits = model.inputActions.count == model.api.actions.count ? "" : "guard _isInput(_input) else { return false }\n"
        let slowApply = "_heldStep(&_model) { try $0._systemSteps(for: _input) }"
        let direct = inPlaceInputs()
        let apply = !model.api.actions.isEmpty ? admits + (direct.isEmpty ? "return " + slowApply : """
            let _ran = SwiftTLA._stepInPlace { () throws -> SwiftTLA.TLAValue.BooleanLiteralType? in
                \(direct.joined(separator: "\n"))
                return nil
            }
            if let _ran { return _ran }
            return \(slowApply)
            """) : uninhabited ? "" : "false"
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
        let outputs = model.effectsType == nil ? "[]" : """
            {
                defer { _model._swiftTLAOutputs._said.removeAll(keepingCapacity: true) }
                return _model._swiftTLAOutputs._said
            }()
            """
        // The struct a run loads asks the app's gateway, which the run carries (`ServiceCalls`), directly.
        let connects = model.authoredHeader?.servicesAnswerInPlace == true
        let loaded = connects ? """
            var _model = try _systemModel()
            if let _gateway = SwiftTLA._inPlaceGateway((any \(type).Services).self) { _model._swiftTLAConnect(_gateway) }
            return _model
            """ : "try _systemModel()"
        let running = model.api.actions.isEmpty || model.authoredHeader?.awaitsServices == true ? "" : """
            @_documentation(visibility: internal)
            public func _heldLoaded() throws -> \(type) {
                \(loaded)
            }
            @_documentation(visibility: internal)
            public static func _heldTakeOutputs(_ _model: inout \(type)) -> [Output] {
                \(outputs)
            }
            @_documentation(visibility: internal)
            public static func _heldSaid(_ _model: \(type)) -> SwiftTLA.TLAValue.BooleanLiteralType {
                \(model.effectsType == nil ? "false" : "!_model._swiftTLAOutputs._said.isEmpty")
            }
            @_documentation(visibility: internal)
            public func _heldSame(as _other: Self) -> SwiftTLA.TLAValue.BooleanLiteralType {
                _execution == _other._execution
            }
            @_documentation(visibility: internal)
            public mutating func _liveRunHeld(_ _action: Action?, everyStep _everyStep: SwiftTLA.TLAValue.BooleanLiteralType,
                                              committed _committed: inout SwiftTLA.TLAValue.IntegerLiteralType,
                                              deliver _deliver: ([Output], Self) throws -> Void) throws -> SwiftTLA.TLAValue.BooleanLiteralType {
                try SwiftTLA._runHeld(&self, input: _action, everyStep: _everyStep, committed: &_committed, deliver: _deliver)
            }
            """
        return """
            \(running)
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
            public static func _heldApply(_ _input: Action, on _model: inout \(type)) -> SwiftTLA.TLAValue.BooleanLiteralType {
                \(apply)
            }
            @_documentation(visibility: internal)
            public static func _heldIsQuiet(_ _model: \(type)) -> SwiftTLA.TLAValue.BooleanLiteralType {
                let _machine = _heldMachine(_model)
                for _turn in _heldTurns where (try? _machine._systemInsideSteps(_turn).isEmpty) == false { return false }
                return true
            }
            private static func _heldStep(
                _ _model: inout \(type),
                _ _steps: (Self) throws -> [(member: Self, requests: [SwiftTLA.TransitionEffectObservation])]
            ) -> SwiftTLA.TLAValue.BooleanLiteralType {
                guard let _outcomes = try? _steps(_heldMachine(_model)), !_outcomes.isEmpty else { return false }
                let _step = _outcomes[SwiftTLA._heldPick(below: _outcomes.count)]
                guard \(model.effectsType == nil && members.isEmpty ? "let" : "var") _next = try? _step.member._systemModel()
                else { return false }
                \(keeps)\(says)
                _model = _next
                return true
            }
            """
    }
}
