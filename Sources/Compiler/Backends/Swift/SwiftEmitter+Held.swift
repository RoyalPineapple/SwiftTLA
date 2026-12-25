import SwiftTLA
import SwiftTLACheckedModel

extension SwiftEmitter {
    /// The model's entries for the one model protocol (`_LinkedModel`, which the macro writes from them): each inside
    /// step and each input taken on the author's struct, by calling the author's method on it in place (`_authoredTurn`,
    /// `inPlaceInputs`). A step that cannot run in place is a compile error (`heldSource`).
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
                    : ", \(variable(field.id)): _model._swiftTLAOutputs._said.map(type(of: _model._swiftTLAOutputs)._observation)"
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

    /// The kept values of the one process, when the struct stores them all: nil for a model with several processes, a
    /// family, or a request to a linked member, whose kept values stay in the machine. Empty when it keeps none.
    func keptFields() -> [KeptField]? {
        guard model.surface.authoredStruct != nil, let process = authoredProcesses.first, authoredProcesses.count == 1,
              process.family == nil, let plan = process.plan, plan.waiting == nil, plan.forwarded.isEmpty, !plan.storesFrames,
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
    /// no service. Each returns true; a refusal is false (`_stepInPlace`). Keyed by the input's case.
    func inPlaceInputs() -> [String: String] {
        let inPlace = model.surface.authoredStruct?.inPlaceSteps ?? []
        let picking = model.surface.authoredStruct?.pickingSteps ?? []
        guard !inPlace.isEmpty || !picking.isEmpty, model.authoredHeader?.awaitsServices != true else { return [:] }
        return Dictionary(uniqueKeysWithValues: model.api.actions.compactMap { action -> (String, String)? in
            guard let method = authoredMethod(of: action.compiledAction), method.turn == nil,
                  inPlace.contains(method.name) || picking.contains(method.name) else { return nil }
            let values = action.bindings.indices.map { "_\($0)" }
            let pattern = values.isEmpty ? "" : "(" + values.map { "let " + $0 }.joined(separator: ", ") + ")"
            let arguments = zip(method.labels, values).map { label, value in label.map { "\($0): \(value)" } ?? value }
            // An input's answer goes to no one here: a caller's reply is routed by the link, not by this step.
            let invoke = "_model.`\(method.name)`(\(arguments.joined(separator: ", ")))"
            let call = returnsValue(method.name) ? "_ = try SwiftTLA._authoredResult(\(invoke))" : "try SwiftTLA._authoredStep(\(invoke))"
            // A step that makes a choice tries the next value when a run is refused (`_pickInPlace`).
            let take = inPlace.contains(method.name) ? call
                : "try SwiftTLA._pickInPlace({ \(call) })"
            let admits = values.isEmpty ? "" : "guard _admits(_input, on: _model) else { return false }\n"
            var step = take
            // It asks before its first write (`inPlaceSteps`), so the struct it asks about holds the state it started in.
            if asksEnabledness(action.compiledAction) {
                step = "try SwiftTLA._withAuthoredEnablednessInPlace({ (_action: Action, _start: \(model.typeName)) in "
                    + "try _heldMachine(_start).isEnabled(_action) }) { \(step) }"
            }
            return (action.swiftIdentifier, "if case .\(action.swiftIdentifier)\(pattern) = _input {\n" + admits + "\(step)\nreturn true\n}")
        })
    }

    /// The numbers of the inside steps that run on the struct (`_authoredTurn`), counted from 1.
    func inPlaceTurnNumbers() -> [Int] {
        guard let authored = model.surface.authoredStruct, authored.processes.count == 1, locatesPosition else { return [] }
        return model.insideTurnActions.enumerated().compactMap { index, action in
            memberInPlaceTurn(action, index: index, quiet: false).map { _ in index + 1 }
        }
    }

    /// A step the generated Swift cannot take on the author's struct: refused where the model is compiled.
    func notInPlace(_ action: GeneratedMachineAPI.Action) -> CompilationDiagnostic {
        let name = authoredMethod(of: action.compiledAction)?.name ?? action.swiftIdentifier
        return CompilationDiagnostic(code: .unsupportedAuthoredStep, stage: .validation, path: "actions.\(name)",
            expected: "a step that runs on the model's struct: every refusal before its first write",
            actual: "'\(name)' cannot run on the struct in place \(debugWhy(action))",
            nextSafeAction: "Move each `try #when`, `isEnabled` and choice in '\(name)' above its first change.")
    }

    func heldSource(fields: String, stored: String, turns: Int) throws -> String {
        let type = model.typeName
        // The struct's configuration passed `Configuration`'s checks when the model started, so they cannot fail here.
        // An authored configuration's initializer throws only when it has checks.
        let checks = model.authoredHeader?.configuration == nil || !model.constrainedConfigurationFields.isEmpty
        let configuration = program.layout.parameters.isEmpty ? "" : ", configuration: \(checks ? "try! " : "")Configuration("
            + program.layout.parameters.map { "\($0.reference.name): _model.`\($0.reference.name)`" }.joined(separator: ", ") + ")"
        let numbers = turns == 0 ? "[]" : "Array(1...\(turns))"
        // Every turn runs on the struct; one that cannot is refused here, at compile time.
        let direct = Set(inPlaceTurnNumbers())
        if let left = (1...max(turns, 1)).first(where: { turns > 0 && !direct.contains($0) }) {
            throw notInPlace(model.insideTurnActions[left - 1])
        }
        let take = turns == 0 ? "false" : "(try? _authoredTurn(_turn, on: &_model)) ?? false"
        // An `Action` with no case is never passed, and the body of a function taking one is empty.
        let modeled = Set(model.api.actions.map(\.swiftIdentifier))
        let uninhabited = !model.surface.actionCases.values.contains { !modeled.contains($0.identifier) }
        // An inside step named as an input is refused the other way, which says why (`inputGuard`).
        let admits = model.inputActions.count == model.api.actions.count ? "" : "guard _isInput(_input) else { return false }\n"
        let inputs = inPlaceInputs()
        // Every input runs on the struct; one that cannot is refused here, at compile time.
        let named = Set(model.inputActions.map(\.action.swiftIdentifier))
        if let left = model.api.actions.first(where: { named.contains($0.swiftIdentifier) && inputs[$0.swiftIdentifier] == nil }) {
            throw notInPlace(left)
        }
        let apply = !model.api.actions.isEmpty ? admits + """
            return SwiftTLA._stepInPlace { () throws -> SwiftTLA.TLAValue.BooleanLiteralType? in
                \(inputs.values.sorted().joined(separator: "\n"))
                return nil
            } ?? false
            """ : uninhabited ? "" : "false"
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
        let running = model.api.actions.isEmpty ? "" : """
            @_documentation(visibility: internal)
            public mutating func _liveRunOnModel(_ _action: Action?, everyStep _everyStep: SwiftTLA.TLAValue.BooleanLiteralType,
                                                 guarded _guarded: SwiftTLA.TLAValue.BooleanLiteralType,
                                                 committed _committed: inout SwiftTLA.TLAValue.IntegerLiteralType,
                                                 deliver _deliver: ([Output], Self) throws -> Void) throws -> SwiftTLA.TLAValue.BooleanLiteralType {
                try SwiftTLA._runOnModel(&self, input: _action, everyStep: _everyStep, guarded: _guarded, committed: &_committed,
                                         loaded: \(loaded), store: { Self._heldMachine($0) }, deliver: _deliver)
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
            """
    }

    func debugWhy(_ action: GeneratedMachineAPI.Action) -> String {
        guard let authored = model.surface.authoredStruct else { return "noAuthored" }
        var why: [String] = []
        if authored.processes.count != 1 { why.append("processes") }
        if authored.processes.first?.plan == nil { why.append("noPlan") }
        if authored.processes.first?.plan?.storesFrames == true { why.append("frames") }
        if !locatesPosition { why.append("noLocate") }
        if let m = authoredMethod(of: action.compiledAction) {
            if !m.labels.isEmpty { why.append("labels") }
            if !authored.inPlaceSteps.contains(m.name) { why.append("notInPlaceStep") }
            if authored.writtenFields[m.name] == nil { why.append("noWritten") }
            if let p = m.turn { why.append("turn \(p)") } else { why.append("noTurn") }
            if let i = model.insideTurnActions.firstIndex(of: action), let k = authored.processes.first?.turns[i].resultKind {
                why.append("kind \(k)")
            }
        } else { why.append("noMethod") }
        if !action.bindings.isEmpty { why.append("bindings") }
        if asksEnabledness(action.compiledAction) { why.append("enabledness") }
        return why.joined(separator: ",")
    }
}
