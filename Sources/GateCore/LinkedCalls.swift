import SwiftTLACheckedModel

/// The message shape carried by a checked linked queue. Ordinary one-way messages
/// keep their original cases. A return-bearing action additionally carries the caller.
struct LinkedCalls {
    static let caller = ModelType.Record(name: "LinkedReturnAddress", fields: [
        .init(name: "path", type: .array(.string)), .init(name: "copy", type: .int),
        .init(name: "family", type: .array(.int)), .init(name: "process", type: .string),
        .init(name: "site", type: .int), .init(name: "service", type: .string),
        .init(name: "operation", type: .string), .init(name: "retired", type: .bool)
    ])
    static let address = ModelType.Record.Field(name: "_caller", type: .record(caller))

    /// A process field after containment. Paths are through the original checked records.
    struct Storage {
        let field: FieldID
        var path: [Int] = []

        func carried(by held: Held) -> Storage {
            Storage(field: held.field, path: [held.member.positions[field.index]!] + path)
        }

        func read(in scope: Scope, at span: SourceSpan) throws(Expr.Malformed) -> Expr {
            var value = Expr.field(field, scope.fields[field.index].type, at: span)
            for index in path { value = try .recordField(value, index, at: span) }
            return value
        }

        func write(_ value: Expr, in scope: Scope, at span: SourceSpan) throws(Expr.Malformed) -> Stmt {
            func replacing(_ original: Expr, _ remaining: ArraySlice<Int>) throws(Expr.Malformed) -> Expr {
                guard let first = remaining.first else { return value }
                let part = try Expr.recordField(original, first, at: span)
                return try .recordWith(original, first, replacing(part, remaining.dropFirst()), at: span)
            }
            let root = Expr.field(field, scope.fields[field.index].type, at: span)
            return .assign(field, try replacing(root, ArraySlice(path)), span)
        }
    }

    /// A checked invocation waiting to meet its service binding. Carrying does not
    /// execute it or replace its lexical argument expressions with synthetic inputs.
    struct Invocation {
        var action: Int
        var service: String
        let requestedRole: String
        let operation: String
        var arguments: [Expr]
        var path: [String] = []
        let process: String
        let site: Int
        let family: Model.Parameter?
        var position: Storage
        var waiting: Storage
        var result: Storage
        let positions: ModelType.Enumeration
        let continuation: Int?
        let span: SourceSpan

        init(_ call: Model.Process.Plan.Call, process: Model.Process, site: Int, action: Int) {
            self.action = action
            service = call.role
            requestedRole = call.role
            operation = call.operation
            arguments = call.arguments
            self.process = process.name.swift
            self.site = site
            family = process.family
            position = Storage(field: process.position)
            waiting = Storage(field: call.waiting)
            result = Storage(field: call.result)
            positions = process.positions
            continuation = call.continuation
            span = call.span
        }

        func carried(by held: Held, action: Int, arguments: [Expr]) throws(Refusal) -> Self {
            guard held.copies == nil else {
                throw Refusal(message: "A linked return requires a live caller identity for a keyed copy.", span: span)
            }
            var call = self
            call.action = action
            call.path.insert(held.name.hasPrefix("$") ? String(held.name.dropFirst()) : held.name, at: 0)
            if let binding = held.bindings[service] { call.service = String(binding.drop(while: { $0 == "$" })) }
            call.position = position.carried(by: held)
            call.waiting = waiting.carried(by: held)
            call.result = result.carried(by: held)
            call.arguments = arguments
            return call
        }

        private func familyKey(at span: SourceSpan) -> Expr? {
            family.map { .parameter(ParameterID(0), $0.type, at: span) }
        }

        func addressValue() throws(Expr.Malformed) -> Expr {
            try addressValue(familyKey(at: span))
        }

        private func addressValue(_ key: Expr?) throws(Expr.Malformed) -> Expr {
            try .record(LinkedCalls.caller, [
                .arrayLiteral(path.map { .string($0, at: span) }, of: .string, at: span), .int(0, at: span),
                .arrayLiteral(key.map { [$0] } ?? [], of: .int, at: span), .string(process, at: span),
                .int(site, at: span), .string(requestedRole, at: span), .string(operation, at: span), .bool(false, at: span)
            ], at: span)
        }

        func enqueue(to held: Held, in scope: Scope) throws(Expr.Malformed) -> Stmt {
            let requests = held.member.requests
            guard let inbox = held.queues?.inbox, let index = requests.cases.firstIndex(where: { $0.name == operation }) else {
                throw Expr.Malformed(description: "Unknown linked call \(service).\(operation)")
            }
            let message = try Expr.enumCase(requests, index, values: arguments + [addressValue()], at: span)
            let list = try held.queue(inbox, type: .array(.enumeration(requests)), at: span)
            return try held.writing(.apply(.arrayAppending, [list, message], at: span), to: inbox, at: span)
        }

        /// The front return names its exact call site and family member. Delivery
        /// only restores storage and control; no authored business code runs here.
        func deliver(_ caller: Expr, value: Expr, in scope: Scope) throws(Expr.Malformed) -> (Expr, [Stmt]) {
            let key = try family.map { _ in
                try Expr.apply(.arraySubscript, [try .recordField(caller, 2, at: span), .int(0, at: span)], at: span)
            }
            let matches = try Expr.apply(.equal, [caller, addressValue(key)], at: span)
            func read(_ storage: Storage) throws(Expr.Malformed) -> Expr {
                let held = try storage.read(in: scope, at: span)
                return try key.map { try .apply(.dictValue, [held, $0], at: span) } ?? held
            }
            func write(_ storage: Storage, _ value: Expr) throws(Expr.Malformed) -> Stmt {
                let held = try storage.read(in: scope, at: span)
                let updated = try key.map { try Expr.apply(.dictSetting, [held, $0, value], at: span) } ?? value
                return try storage.write(updated, in: scope, at: span)
            }
            let expected = try Expr.enumCase(positions, site, at: span)
            let next = try Expr.enumCase(positions, continuation ?? positions.cases.count - 1, at: span)
            let stored = try read(result)
            let payload = stored.type == value.type ? value : try Expr.apply(.optionalSome, [value], at: span)
            let waitingNow = try read(waiting)
            let atSite = try Expr.apply(.equal, [try read(position), expected], at: span)
            return (matches, [.when(waitingNow, span), .when(atSite, span), try write(result, payload),
                try write(waiting, .bool(false, at: span)), try write(position, next)])
        }
    }
}

extension Member {
    var requests: ModelType.Enumeration {
        let cases = zip(inputs.cases, model.actions.prefix(authored)).map { input, action in
            ModelType.Enumeration.Case(name: input.name, text: input.text,
                fields: input.fields + (action.result == nil ? [] : [LinkedCalls.address]))
        }
        return .init(name: inputs.name, cases: cases, effects: true)
    }

    var ordinaryOutputs: ModelType.Enumeration? {
        guard let outputs, case .array(.enumeration(let family)) = model.fields[outputs.index].type else { return nil }
        return family
    }

    var replies: ModelType.Enumeration? {
        let results = model.actions.prefix(authored).compactMap { action -> ModelType.Enumeration.Case? in
            guard let result = action.result else { return nil }
            let name = "_return_" + action.name.swift
            return .init(name: name, text: name, fields: [.init(name: "result", type: result.type), LinkedCalls.address])
        }
        guard !results.isEmpty else { return ordinaryOutputs }
        return .init(name: ordinaryOutputs?.name ?? model.name.swift + ".Returns",
                     cases: (ordinaryOutputs?.cases ?? []) + results, effects: true)
    }
}

extension Member {
    /// A message forwarded from an expression is retagged without evaluating
    /// it again. Its ordinary cases occupy the same indices in the outbox.
    func routedOutput(_ output: Expr, replies: ModelType.Enumeration, at span: SourceSpan) throws(Expr.Malformed) -> Expr {
        guard let ordinary = ordinaryOutputs else { throw Expr.Malformed(description: "Missing ordinary output type") }
        if replies == ordinary { return output }
        if case .enumCase(let index, let parts) = output.kind {
            return try .enumCase(replies, index, values: parts, at: span)
        }
        func convert(_ index: Int) throws(Expr.Malformed) -> Expr {
            let payload = try ordinary.payload(index).indices.map { position throws(Expr.Malformed) in
                try Expr.caseField(output, index, position, at: span)
            }
            let value = try Expr.enumCase(replies, index, values: payload, at: span)
            guard index < ordinary.cases.count - 1 else { return value }
            return try .conditional(.isCase(output, index, at: span), value, convert(index + 1), at: span)
        }
        guard !ordinary.cases.isEmpty else { throw Expr.Malformed(description: "No ordinary output cases") }
        return try convert(0)
    }
}
