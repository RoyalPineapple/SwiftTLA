import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAExport

/// The runtime records the addressed operation, its arguments in order and
/// the complete caller path. Bind those values to the checked wire schema
/// before comparing native evidence with the independently emitted module.
package struct LinkedProjection: Sendable {
    private struct Wire: Sendable {
        let role: String
        let input: Bool
        let field: TLAStateProjection.Token
        let messages: ModelType.Enumeration
    }

    private var wires: [String: Wire] = [:]
    private var deliveries: [String: String] = [:]

    init?(model: CheckedModel, names: ExportedNames) throws {
        for field in model.fields where field.storage == .queue {
            let path = field.name.swift.split(separator: ".")
            guard path.count == 2, path[0].first == "$", path[1] == "inbox" || path[1] == "outbox" else { continue }
            let role = String(path[0].dropFirst())
            let input = path[1] == "inbox"
            let type: ModelType
            if case .dictionary(_, let queue) = field.type { type = queue } else { type = field.type }
            let action = String(path[0]) + (input ? ".receive" : ".outputs")
            let key = input ? "self__send_" + role : role + "_outputs"
            guard case .array(.enumeration(let messages)) = type,
                  let name = names.variables.first(where: { $0.value == field.name.swift })?.key,
                  let token = TLAStateProjection.Token(validating: name.text),
                  let delivery = names.actions.first(where: { $0.value == action })?.key,
                  wires["_queue_" + key] == nil else { throw TLAStateProjectionDiagnostic.invalidKey(path: field.name.swift) }
            wires["_queue_" + key] = Wire(role: role, input: input, field: token, messages: messages)
            deliveries["deliver_" + key] = delivery.text
        }
        if wires.isEmpty { return nil }
    }

    func action(_ call: FormalActionCall) -> FormalActionCall {
        guard let label = deliveries[call.name] else { return call }
        return FormalActionCall(name: label, arguments: call.arguments)
    }

    func state(_ source: TLAStateProjection) throws -> TLAStateProjection {
        try .init(validating: source.entries.map { entry in
            guard let wire = wires[entry.token.description] else { return entry }
            return .init(token: wire.field, value: try project(entry.value, on: wire))
        })
    }

    private func project(_ queue: TLAValue, on wire: Wire) throws -> TLAValue {
        if case .function(let copies) = queue { return .function(try copies.mapValues { try project($0, on: wire) }) }
        let invalid = TLAStateProjectionDiagnostic.invalidValue(path: wire.field.description)
        guard case .tuple(let messages) = queue else { throw invalid }
        return .tuple(try messages.map { message in
            guard case .record(let tag) = message, tag.fields.count == 1, let operation = tag.fields.first else { throw invalid }
            if !wire.input, !operation.name.hasPrefix("_return_") { return message }
            guard case .record(let payload) = operation.value else { throw invalid }
            let name: String
            if wire.input {
                guard operation.name == "_send_" + wire.role, case .string(let action)? = payload.value(named: "action")
                else { throw invalid }
                name = action
            } else {
                name = operation.name
            }
            guard let definition = wire.messages.cases.first(where: { $0.name == name }) else { throw invalid }
            guard payload.fields.count == definition.fields.count + (wire.input ? 1 : 0) else { throw invalid }
            let fields: [TLARecord.Field] = try definition.fields.enumerated().map { index, field in
                if field.name == "_caller" {
                    guard case .enumeration(let routes) = field.type, case .record(let caller)? = payload.value(named: "_caller")
                    else { throw invalid }
                    let operation = wire.input ? name : String(name.dropFirst("_return_".count))
                    return .init(field.name, try address(caller, role: wire.role, operation: operation, routes: routes))
                }
                let key = wire.input ? "value\(index + 1)" : field.name
                guard let value = payload.value(named: key) else { throw invalid }
                return .init(field.name, value)
            }
            let body: TLAValue = fields.isEmpty ? .tuple([]) : .record(TLARecord(fields))
            return .record(TLARecord([.init(definition.text, body)]))
        })
    }

    private func address(_ caller: TLARecord, role: String, operation: String, routes: ModelType.Enumeration) throws -> TLAValue {
        let invalid = TLAStateProjectionDiagnostic.invalidValue(path: operation + "._caller")
        guard case .tuple(let path)? = caller.value(named: "path"),
              case .string(let process)? = caller.value(named: "process"),
              case .int(let site)? = caller.value(named: "site"),
              case .bool(let retired)? = caller.value(named: "retired"),
              case .tuple(let family)? = caller.value(named: "family"),
              caller.value(named: "operation") == .string(operation) else { throw invalid }
        var copy: Int?
        var terminal = role
        let roles = try path.map { item -> String in
            guard case .record(let hop) = item, case .string(let role)? = hop.value(named: "role"),
                  case .string(let requirement)? = hop.value(named: "requirement"),
                  case .tuple(let ids)? = hop.value(named: "copy") else { throw invalid }
            terminal = requirement
            if !ids.isEmpty {
                guard copy == nil, ids.count == 1, case .int(let id) = ids[0] else { throw invalid }
                copy = id
            }
            return role
        }
        let route = path.isEmpty ? "self" : (roles + [process, String(site)]).joined(separator: ".")
        guard caller.value(named: "service") == .string(terminal),
              let tag = routes.cases.first(where: { $0.name == route }) else { throw invalid }
        var fields: [TLARecord.Field] = [.init("site", .int(site)), .init("retired", .bool(retired))]
        if let copy {
            guard case .identifier(let model)? = tag.fields.first(where: { $0.name == "copy" })?.type else { throw invalid }
            fields.append(.init("copy", .constant(model + String(copy))))
        }
        if !family.isEmpty {
            guard family.count == 1 else { throw invalid }
            fields.append(.init("family", family[0]))
        }
        guard fields.map(\.name) == tag.fields.map(\.name) else { throw invalid }
        return .record(TLARecord([.init(tag.text, .record(TLARecord(fields)))]))
    }
}
