import SwiftTLA
import SwiftTLACheckedModel

extension SwiftEmitter {
    struct CheckedTurn {
        let entry: String
        let call: String
        let destination: String
    }

    /// The ordinary machine and the in-place loop select the same physical label.
    func checkedDestination(_ value: SwiftTLACheckedModel.Expr, process: SwiftTLACheckedModel.Model.Process) throws -> String {
        guard case .enumCase(let index, _) = value.kind else { throw unsupported("a process destination") }
        if index == process.steps.count { return try processDestination(nil) }
        return try processDestination(checkedAction(at: index, in: process))
    }

    func checkedAction(at index: Int, in process: SwiftTLACheckedModel.Model.Process) throws -> String {
        guard process.steps.indices.contains(index) else { throw unsupported("a process turn outside the checked plan") }
        let name = process.positions.cases[index].name
        guard let to = model.surface.authoredStruct?.process?.turns.first(where: { $0.name == name }) else {
            throw unsupported("a process destination without a turn")
        }
        return to.action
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

    /// The gate has already followed the procedure calls and assigned every
    /// step to its position. Call the original method once for each choice and
    /// use its actual return to continue from this snapshot.
    func checkedTurn(
        _ turn: GeneratedSurface.ProcessTurn, process: SwiftTLACheckedModel.Model.Process,
        binding: BinderID?, here: String, kept: inout [VariableID: String]
    ) throws -> CheckedTurn {
        guard let plan = process.plan, let index = process.positions.cases.firstIndex(where: { $0.name == turn.name }),
              plan.turns.indices.contains(index) else { throw unsupported("a process turn with no checked call") }
        let call = plan.turns[index]
        var written: Set<FieldID> = []
        var slots: [FieldID: VariableID] = [:]
        let locals = plan.storedLocals
        let storage = plan.forwarded.merging(locals.map { ($0.field, $0.storageName) }) { name, _ in name }
        for (id, name) in storage {
            guard let field = program.layout.variables.first(where: { $0.declaration.name == name }) else {
                throw unsupported("a missing process local")
            }
            slots[id] = field.id
        }
        func slot(_ id: FieldID, before: Bool) throws -> String {
            guard let value = slots[id] else { throw unsupported("a process argument outside the saved locals") }
            return before || !written.contains(id) ? try stateValue(value) : "_kept\(id.index)"
        }
        func read(_ value: SwiftTLACheckedModel.Expr, bound: [LocalID: String]? = nil) throws -> String {
            switch value.kind {
            case .int(let number): return String(number)
            case .bool(let flag): return String(flag)
            case .string(let text): return String(reflecting: text)
            case .parameter:
                guard let binding else { throw unsupported("a process identifier outside a family") }
                return binder(binding)
            case .field(let field): return try slot(field, before: bound != nil)
            case .local(let local):
                guard let name = bound?[local] else { throw unsupported("an unbound process argument") }
                return name
            case .apply(let operation, let operands):
                let parts = try operands.map { try read($0, bound: bound) }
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
                    return "_to = \(try checkedDestination(value, process: process))"
                case .branch(let test, let yes, let no, _):
                    return "if \(try read(test)) {\n\(try move(yes))\n} else {\n\(try move(no))\n}"
                default: throw unsupported("a process continuation")
                }
            }.joined(separator: "\n")
        }
        var bound: [LocalID: String] = [:]
        let values = try call.bindings.map { statement -> String in
            guard case .local(let id, let value, _) = statement else { throw unsupported("a process binding") }
            let argument = try read(value, bound: bound)
            bound[id] = argument
            return argument
        }
        let arguments = Array(values.suffix(turn.labels.count))
        let inputs = zip(turn.labels, arguments).map { label, value in label.map { "\($0): \(value)" } ?? value }
        let invoke = "$0.`\(turn.name)`(\(inputs.joined(separator: ", ")))"
        let saved = call.result.flatMap { plan.forwarded[$0] == nil ? $0 : nil }
        let entry: String, method: String, result: String, progresses: Bool
        switch turn.result {
        case .unit:
            entry = ""
            method = "try SwiftTLA._authoredStep(\(invoke))"
            result = ""
            progresses = false
        case .progressUnit, .progressBoolean, .progressValue:
            entry = "var _turn = SwiftTLA.Progress<\(turn.payload ?? "Void")>.pending"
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
            guard let payload = turn.payload else { throw unsupported("a process step without a payload") }
            entry = "var _turn: (\(payload))?"
            method = "_turn = .some(try SwiftTLA._authoredResult(\(invoke)))"
            result = "SwiftTLA._handedValue(_turn)"
            progresses = false
        }
        var body = ""
        if let decision = plan.immediateDecision(call) {
            body = """
            if let _present = \(result) {
                if _present { \(try move(decision.yes)) } else { \(try move(decision.no)) }
            } else { \(try move(decision.absent)) }
            """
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
        var destination = "let _to: _ControlLocation\n"
        for local in locals where written.contains(local.field) {
            let name = try slot(local.field, before: false)
            destination += "var \(name) = \(try slot(local.field, before: true))\n"
            if let field = slots[local.field] { kept[field] = name }
        }
        return CheckedTurn(entry: entry, call: method, destination: destination + body)
    }
}
