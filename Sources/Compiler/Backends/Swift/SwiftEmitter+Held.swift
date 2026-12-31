import SwiftTLA
import SwiftTLACheckedModel

extension SwiftEmitter {
    var holdsControls: Bool {
        program.layout.variables.allSatisfy {
            stateMemberNames[$0.id] != nil || heldControl($0, on: "_model") != nil
        }
    }

    var positionOwner: String { model.surface.isOwnPart ? model.typeName : "Self" }

    /// Read control fields for execution, identity and projection from the same storage.
    func heldControl(_ field: CompiledVariableLayout, on value: String, arriving: Bool = false) -> String? {
        if field.declaration.origin == .compiler && field.declaration.name == TransitionEffectCall.root {
            guard model.effectsType != nil else { return "[SwiftTLA.TransitionEffectObservation]()" }
            return arriving ? "\(value)._swiftTLAArriving ?? []" : "SwiftTLA._heldOutputs(\(value)._swiftTLAOutputs)"
        }
        if let ordinal = authoredProcesses.indices.first(where: { field.id == counter(of: $0)?.id }), locatesPosition {
            let suffix = positionSuffix(of: ordinal)
            let place = "\(value)._swiftTLAPosition\(suffix)"
            return authoredProcesses[ordinal].family == nil ? "\(positionOwner)._authoredLocation\(suffix)(\(place))"
                : "\(positionOwner)._storedPositions\(suffix)(\(place))"
        }
        return keptFields()?.first(where: { $0.variable == field.id }).map { "\(value).\(localPath)\($0.property)" }
    }

    /// A value the one process keeps between its turns (`let n = try await pick()`, a loop counter), stored in the
    /// author's struct beside its position, `_swiftTLAKept_<name>`, in the machine's own representation. A machine
    /// loaded from the struct takes it from there, and one stored into the struct puts it there, so a model held by
    /// another, whose machine is only a template, keeps it between steps; and a turn taken on the struct in place
    /// reads its arguments from it and keeps its result in it.
    struct KeptField {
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
            fields.append(.init(variable: variable.id, property: "_swiftTLAKept" + suffix + "_" + local.name,
                type: type, start: start, indexed: process.family != nil))
        }
        if plan.waiting != nil {
            guard let name = plan.waitingStorageName,
                  let variable = program.layout.variables.first(where: { $0.declaration.name == name }) else { return nil }
            fields.append(.init(variable: variable.id, property: "_swiftTLAWaiting",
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
                    type = "[\(keptOwner).\(record)]"
                    initial = "[]"
                } else {
                    guard let slot, let native = try? swiftType(value) else { return nil }
                    property = "_swiftTLAArgument\(slot)"
                    type = native
                    guard let zero = try? procedureSlot(slot, in: [], type: value, member: nil) else { return nil }
                    initial = zero
                }
                fields.append(.init(variable: variable.id, property: property,
                    type: key.map { "[\($0): \(type)]" } ?? type, start: initial, indexed: key != nil))
            }
        }
        return fields
    }

    /// The kept fields live on the authored value. Their synthetic frame type and
    /// family initializer live alongside the operation that resumes the process.
    private var keptOwner: String {
        model.typeName
    }

    /// A declaration without an indexed frame needs no binding on insertion.
    static let noCopyFamily = """
        @_documentation(visibility: internal)
        public mutating func _swiftTLAStartCopy() {}
        """

    // A module binding can only add nested types and methods in an
    // extension. The declaring macro owns the single slot for these locals.
    var localPath: String { model.surface.targetBinding ? "_swiftTLALocals." : "" }

    /// The struct's stored kept values (`keptFields`).
    func keptDeclarations() -> String {
        var fields = (keptFields() ?? []).map { "var \($0.property): \($0.type) = \($0.indexed ? "[:]" : $0.start)" }
        if startsOwnedFamilies {
            fields.append("var _swiftTLAFamiliesStarted: SwiftTLA.TLAValue.BooleanLiteralType = false")
        }
        if model.surface.targetBinding, !authoredProcesses.isEmpty {
            fields = ["struct _SwiftTLALocals: Swift.Sendable {\n\(fields.joined(separator: "\n"))\n}"]
        }
        if startsOwnedFamilies {
            fields.append("""
                // A loaded population can be empty. Only a value made by the author still needs its members bound.
                @_documentation(visibility: internal)
                public mutating func _swiftTLAStartCopy() {
                    if !\(localPath)_swiftTLAFamiliesStarted { \(keptOwner)._startFamilies(&self) }
                }
                @_documentation(visibility: internal)
                public static func _swiftTLAStartCopies(_ _copies: inout [SwiftTLA.MemberID<Self>: Self]) {
                    for _index in _copies.indices { _copies.values[_index]._swiftTLAStartCopy() }
                }
                """)
        } else if model.isSystemMember || readsOwnedValue {
            fields.append(Self.noCopyFamily)
        }
        return fields.joined(separator: "\n")
    }

    var startsOwnedFamilies: Bool { model.isSystemMember && hasTurnBindings && locatesPosition && keptFields() != nil }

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
                return "_model.\(localPath)\(field.property)[\(key)] = \(field.start)"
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
                _model.\(localPath)_swiftTLAFamiliesStarted = true
            }
            """
    }

    var hasTurnBindings: Bool { authoredProcesses.contains { $0.family != nil } }

    /// A step can leave the holder unchanged while sending through a linked door
    /// or publishing an output. Count both before the holder routes its messages.
    func holderSends(_ value: String) -> String {
        let messages = "(\(value)._swiftTLARequests?.count ?? 0)"
        return model.effectsType == nil ? messages : "\(value)._swiftTLAOutputs._said.count + " + messages
    }

    /// Reuse the checked call, saved reads and destination of the native step.
    /// Action bindings select the same member's counter and locals.
    private func checkedHeldTurnCases(fields: [KeptField]) throws -> [(current: String, take: String, refuses: Bool)] {
        var storage = Dictionary(uniqueKeysWithValues: fields.map { ($0.variable, "_model." + localPath + $0.property) })
        for (field, name) in stateMemberNames { storage[field] = try nativeStateValue(field, from: "_model." + name) }
        return try model.insideTurnActions.enumerated().map { index, action in
            guard let place = authoredMethod(of: action.compiledAction)?.turn,
                  let plan = authoredProcesses[place.process].plan else { throw unsupported("a site without a process") }
            let process = authoredProcesses[place.process]
            let turn = plan.turns[place.index]
            let suffix = positionSuffix(of: place.process)
            let slot = "_swiftTLAPosition" + suffix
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
            // A declaration without a proof of early refusal keeps the attempt local to this binding.
            let authored = model.surface.authoredStruct
            let method = turn.name
            let needsPicker = authored?.inPlaceSteps.contains(method) != true
            let isolated = needsPicker && authored?.pickingSteps.contains(method) != true
            let target = isolated ? "_candidate" : "_model"
            let tentative = isolated ? "var _candidate = _model\n" : ""
            let commit = isolated ? "_model = _candidate\n" : ""
            let step = try checkedTurn(turn, process: place.process, binding: binding, here: location,
                on: target, storage: storage, services: "_services", kept: &writes)
            let save = fields.compactMap { field in
                writes[field.variable].map { "\(target).\(localPath)\(field.property) = \($0)" }
            }.joined(separator: "\n")
            // The checked destinations decide whether this turn can stutter. A
            // turn that advances needs no copy of the value it is about to edit.
            var before = "", unchanged = ""
            // Completing a service request is a physical occurrence, including
            // an unchanged answer or modeled error at the same process position.
            if step.canStay && !turn.isServiceReply {
                var same = ["!_includeStutters", "_to == \(here)"]
                if writes.isEmpty, !model.surface.memberSteps.contains(method),
                   let authored, let written = authored.writtenFields[method],
                   let fields = localWrites(written) {
                    for (number, field) in fields.enumerated() {
                        before += "let _was\(number) = _model.\(field)\n"
                        same.append("_was\(number) == \(target).\(field)")
                    }
                } else {
                    // A suspended frame, member delivery, or incomplete write set
                    // requires the identity of the entire settled value.
                    let identity = "SwiftTLA._HeldKey<\(positionOwner)>"
                    before += "let _before = _includeStutters ? nil : \(identity)(_model)\n"
                    same.append("let _before")
                    same.append("_before == \(identity)(\(target))")
                }
                if authored?.stillSteps.contains(method) != true || model.directOwner {
                    func effects(_ root: String) -> String? {
                        if model.directOwner { return holderSends(root) }
                        return model.effectsType == nil ? nil : "\(root)._swiftTLAOutputs._said.count"
                    }
                    if let start = effects("_model"), let end = effects(target) {
                        before += "let _count = \(start)\n"
                        same.append("_count == \(end)")
                    }
                }
                let refuse = needsPicker ? "throw SwiftTLA.Refusal(reason: \"The turn changes nothing.\")" : "return false"
                unchanged = "if \(same.joined(separator: ", ")) { \(refuse) }"
            }
            let attempt = """
                \(tentative)\(step.entry)
                \(step.call)
                \(step.destination)
                \(target)._swiftTLAPosition\(suffix)\(key) = \(positionOwner)._authoredPosition\(suffix)(_to)
                \(save)
                \(unchanged)
                \(commit)return true
                """
            let take = needsPicker ? "return try SwiftTLA._pickInPlace(choices: _choices) { _choices in\n\(attempt)\n}" : attempt
            let position = "\(slot)\(key) == \(positionOwner)._authoredPosition\(suffix)(\(here))"
            return ("case \(pattern): return self.\(position)", take: """
            case \(pattern):
                guard _model.\(position) else { return false }
                \(before)\(take)
            """, refuses: turn.isServiceReply || authored?.refusingSteps.contains(method) != false)
        }
    }

    /// Compare only a proven set of local scalar writes. Collection identities
    /// and hidden control fields are compared by the typed held-value walk.
    private func localWrites(_ labels: Set<String>) -> [String]? {
        var fields: [String] = []
        for label in labels.sorted() {
            guard model.surface.authoredStruct?.emptyValues[label] == nil,
                  let field = model.api.variables.first(where: { $0.argumentLabel == label }) else { return nil }
            fields.append(field.swiftIdentifier)
        }
        return fields
    }

    /// Keep a typed action for the family identifier. All bindings of one process
    /// turn have one scheduling site, including when its population is empty.
    func familyTurnSource() throws -> String {
        guard hasTurnBindings, locatesPosition, keptFields() != nil else { return "" }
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

    /// The scheduling site is fixed even when no family member is currently bound.
    /// Both a held leaf and a holder dispatch the chosen binding on the authored value.
    func heldTurnSource(turns: Int) throws -> String {
        let type = model.typeName
        let flag = nativeBoolType
        let numbers = turns == 0 ? "[]" : ".init(1...\(turns))"
        let dispatch = hasTurnBindings ? "_turn.action" : "_turn"
        let take: String, current: String
        var refuses = "false"
        if turns == 0 {
            take = "false"
            current = "false"
        } else {
            guard locatesPosition, let fields = keptFields() else {
                throw unsupported("a process turn without a held call")
            }
            let cases = try checkedHeldTurnCases(fields: fields)
            // Only a turn whose step can refuse is tried on a copy. A bound turn's step needs its binding, so its
            // holder runs it in full.
            let probed = cases.indices.filter { cases[$0].refuses }.map { String($0 + 1) }
            if !hasTurnBindings, !probed.isEmpty {
                refuses = """
                    switch _turn.turn {
                    case \(probed.joined(separator: ", ")):
                        return SwiftTLA._probeRefuses(self) {
                            try Self._heldTake(_turn.turn, on: &$0, includeStutters: true, choices: $1, assertions: $2)
                        }
                    default:
                        return false
                    }
                    """
            }
            let selected = hasTurnBindings ? "SwiftTLA._boundAction(_turn, as: Self.Action.self)" : "_turn.turn"
            current = """
                switch \(selected) {
                \(cases.map(\.current).joined(separator: "\n"))
                default: return false
                }
                """
            take = """
                do {
                    switch \(dispatch) {
                    \(cases.map(\.take).joined(separator: "\n"))
                    default: return false
                    }
                } catch is SwiftTLA.Refusal {
                    return false
                }
                """
        }
        return """
            @_documentation(visibility: internal)
            public func \(model.directOwner ? "_currentOwnTurn" : "_turnIsCurrent")(_ _turn: SwiftTLA._OwnedTurn) -> \(flag) {
                \(current)
            }
            @_documentation(visibility: internal)
            public func \(model.directOwner ? "_ownTurnRefuses" : "_turnRefuses")(_ _turn: SwiftTLA._OwnedTurn) -> \(flag) {
                \(refuses)
            }
            @_documentation(visibility: internal)
            public static var _heldTurns: [SwiftTLA.TLAValue.IntegerLiteralType] { \(numbers) }
            @_documentation(visibility: internal)
            public static func _heldTake(_ _turn: \(hasTurnBindings ? "SwiftTLA._BoundTurn<Action>" : nativeIntType), on _model: inout \(type),
                                   includeStutters _includeStutters: \(flag) = false, services _services: SwiftTLA.ServiceCalls? = nil,
                                   choices _choices: SwiftTLA.ChoiceScript?, assertions _assertions: SwiftTLA._AuthoredAssertions?)
                throws -> SwiftTLA.TLAValue.BooleanLiteralType {
                \(take)
            }
            """
    }

    var releaseBuffers: String {
        if model.surface.targetBinding {
            return model.surface.authoredStruct?.emptyValues.isEmpty == false ? "_swiftTLAReleaseBuffers()\n" : ""
        }
        // A live run owns the collection buffers until it stores the result.
        return model.api.variables.compactMap { field in
            model.surface.authoredStruct?.emptyValues[field.argumentLabel].map { "self.\(field.swiftIdentifier) = \($0)\n" }
        }.joined()
    }

    func heldSource(capturesOutputs: Bool, turns: Int) throws -> String {
        let flag = nativeBoolType
        let type = model.typeName
        let modeled = Set(model.api.actions.map(\.swiftIdentifier))
        let uninhabited = !model.surface.actionCases.values.contains { !modeled.contains($0.identifier) }
        let apply: String
        if model.inputActions.isEmpty {
            apply = model.api.actions.isEmpty && uninhabited ? "" : "return false"
        } else {
            apply = """
                guard _admitted || Self._admits(_input, on: self, refusals: _choices?.refusals),
                      let _request = \(type)._stepInput(_input) else { return false }
                return SwiftTLA._stepInPlace(choices: _choices) {
                    _ = try _performStep(_request, choices: _choices, assertions: _assertions)
                    return true
                } == true
                """
        }
        let release = releaseBuffers
        // The authored value keeps its process positions and suspended frames.
        // Capture the effects only on a commit, never on a refusal.
        let projection = capturesOutputs ? """
            @_documentation(visibility: internal)
            public static func _ownedProjection(_ model: Self, binding _: SwiftTLA.SystemLinkReference.Start) throws -> Self {
                var value = model
                value._swiftTLAArriving = SwiftTLA._heldOutputs(model._swiftTLAOutputs)
                value._swiftTLAOutputs._said = []
                return value
            }
            """ : ""
        let store = capturesOutputs ? "try Self._ownedProjection($0, binding: .root)" : "$0"
        let unmoved = capturesOutputs ? "unmoved: { $0 }, " : ""
        let running = model.surface.emitsValueStep && !model.api.actions.isEmpty ? """
            @_documentation(visibility: internal)
            public mutating func _liveRunOnModel(_ _action: Action?, cursor _cursor: SwiftTLA._AuthoredCursor,
                                                 services _services: SwiftTLA.ServiceCalls?,
                                                 admitted _admitted: SwiftTLA.TLAValue.BooleanLiteralType = false,
                                                 everyStep _everyStep: SwiftTLA.TLAValue.BooleanLiteralType,
                                                 schedule _schedule: inout SwiftTLA._TurnOrder,
                                                 deliver _deliver: ([Output], Self) throws -> Void) throws {
                let _loaded = self
                \(release)try SwiftTLA._runOnModel(&self, input: _action, cursor: _cursor, admitted: _admitted, everyStep: _everyStep,
                                         schedule: &_schedule, services: _services, loaded: _loaded, store: { \(store) },
                                         \(unmoved)deliver: _deliver)
            }
            """ : ""
        let dispatch = model.surface.emitsValueStep ? """
            @_documentation(visibility: internal)
            public mutating func _apply(_ _input: Action, admitted _admitted: \(flag),
                                        choices _choices: SwiftTLA.ChoiceScript?, assertions _assertions: SwiftTLA._AuthoredAssertions?)
                -> \(flag) {
                \(apply)
            }
            """ : ""
        return """
            \(running)
            \(projection)
            \(try heldTurnSource(turns: turns))
            \(dispatch)
            """
    }
}
