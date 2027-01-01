import SwiftTLACheckedModel

/// The two physical queues of one resolved linked instance. A return address is a
/// finite sum of the actual call sites that can reach that instance. Each site's
/// payload contains its dynamic identity (for example a process family key).
struct LinkedDelivery {
    /// The next inbox operation is fixed by the head before its own choices
    /// are explored. Preserve this distinction when an outer owner carries
    /// the delivery and resolves additional physical destinations.
    struct Admission {
        typealias Bounds = [MessageDestination: Int]
        let head: Expr
        let afterHead: Int
        let operations: [Bounds]
        let most: Bounds
        let inputOrder: [Int]

        init?(_ body: [Stmt], responses: [String: ResponseRow]) throws(Refusal) {
            guard let start = body.firstIndex(where: { statement in
                if case .branch(let test, _, _, _) = statement { return test.reservation == .receive }
                return false
            }), case .branch(let test, _, _, let at) = body[start] else { return nil }
            let missing = Refusal(message: "The linked delivery lost its bound input dispatch.", span: at)
            guard case .isCase(let head, 0) = test.kind, case .local(let local) = head.kind,
                  case .enumeration(let inputs) = head.type, inputs.cases.count > 1,
                  let bind = body[..<start].firstIndex(where: {
                      if case .local(let id, _, _) = $0 { return id == local }
                      return false
                  }) else { throw missing }
            self.head = head
            afterHead = bind + 1
            let common = Stmt.mostMessages(in: Array(body[..<start] + body[(start + 1)...]),
                throughCopies: true, responses: responses)
            var rows: [Bounds] = []
            var remaining = [body[start]]
            for index in inputs.cases.indices {
                let arm: [Stmt]
                if index + 1 == inputs.cases.count {
                    arm = remaining
                } else {
                    guard remaining.count == 1, case .branch(let tag, let yes, let no, _) = remaining[0],
                          tag.reservation == .receive, case .isCase(let message, let ordinal) = tag.kind,
                          message == head, ordinal == index else { throw missing }
                    arm = yes
                    remaining = no
                }
                let sends = Stmt.mostMessages(in: arm, throughCopies: true, responses: responses)
                rows.append(common.merging(sends) { Stmt.reserving($0, rate: $1) })
            }
            operations = rows
            most = rows.reduce(into: [:]) { $0.merge($1, uniquingKeysWith: max) }
            inputOrder = inputs.cases.indices.sorted { inputs.cases[$0].name < inputs.cases[$1].name }
        }
    }

    let inputs: ModelType.Enumeration
    let outputs: ModelType.Enumeration?
    let address: ModelType.Enumeration
    private let requests: [Int]
    private let returns: [Int: Int]

    init(member: Member, address: ModelType.Enumeration) {
        self.address = address
        let requests = member.returningInputs.map(\.index)
        self.requests = requests
        let source: ModelType.Enumeration?
        if let field = member.outputs,
           case .array(.enumeration(let events)) = member.model.fields[field.index].type {
            source = events
        } else {
            source = nil
        }
        let ordinaryOutputs = source?.cases ?? []
        let outputCases = ordinaryOutputs + member.returningInputs.map { index, resultType in
            let name = "_return_" + member.inputs.cases[index].name
            return ModelType.Enumeration.Case(name: name, text: name, fields: [
                .init(name: "result", type: resultType), .init(name: "_caller", type: .enumeration(address))])
        }
        returns = Dictionary(uniqueKeysWithValues: requests.enumerated().map { ($0.element, ordinaryOutputs.count + $0.offset) })
        var cases = member.inputs.cases
        for index in requests {
            let input = cases[index]
            cases[index] = .init(name: input.name, text: input.text,
                fields: input.fields + [.init(name: "_caller", type: .enumeration(address))])
        }
        inputs = .init(name: member.inputs.name, cases: cases, effects: true)
        outputs = requests.isEmpty ? source : .init(name: member.model.name.swift + ".Delivery", cases: outputCases, effects: true)
    }

    /// The caller payload is generated from the resolved route's typed identities, not from the source spelling.
    func request(operation: String, arguments: [Expr], site: Int, identity: [Expr], at: SourceSpan) throws(Refusal) -> Expr {
        guard let tag = inputs.cases.firstIndex(where: { $0.name == operation }), requests.contains(tag) else {
            throw Refusal(message: "A request must invoke an action that returns a value.", span: at)
        }
        return try build(at) { () throws(Expr.Malformed) -> Expr in
            let caller = try Expr.enumCase(address, site, values: identity, at: at)
            return try Expr.enumCase(inputs, tag, values: arguments + [caller], at: at)
        }
    }

    /// Preserve the recipient from the consumed request, irrespective of other enqueued calls.
    func caller(in message: Expr, action: Int, at: SourceSpan) throws(Refusal) -> Expr? {
        guard requests.contains(action) else { return nil }
        return try build(at) { () throws(Expr.Malformed) -> Expr in
            try Expr.caseField(message, action, inputs.cases[action].fields.count - 1, at: at)
        }
    }

    func reply(to caller: Expr, action: Int, value: Expr, at: SourceSpan) throws(Refusal) -> Expr {
        guard let tag = returns[action], let outputs else {
            throw Refusal(message: "A result must belong to a checked service action.", span: at)
        }
        return try build(at) { () throws(Expr.Malformed) -> Expr in try Expr.enumCase(outputs, tag, values: [value, caller], at: at) }
    }

    /// Widen an authored output into the existing physical outbox, using the
    /// checked output tag and fields. No result can enter the ordinary handler.
    func ordinary(_ value: Expr, at: SourceSpan) throws(Refusal) -> Expr {
        guard let outputs, case .enumeration(let source) = value.type,
              !source.cases.isEmpty, Array(outputs.cases.prefix(source.cases.count)) == source.cases else {
            throw Refusal(message: "Could not lift an ordinary service output.", span: at)
        }
        if outputs == source { return value }
        return try build(at) { () throws(Expr.Malformed) -> Expr in
            func lift(_ tag: Int) throws(Expr.Malformed) -> Expr {
                let payload = try source.payload(tag).indices.map { (index: Int) throws(Expr.Malformed) in
                    try Expr.caseField(value, tag, index, at: at)
                }
                return try Expr.enumCase(outputs, tag, values: payload, at: at)
            }
            if case .enumCase(let tag, let fields) = value.kind {
                return try Expr.enumCase(outputs, tag, values: fields, at: at)
            }
            var lifted = try lift(source.cases.count - 1)
            for tag in source.cases.indices.dropLast().reversed() {
                lifted = try Expr.conditional(.isCase(value, tag, at: at), lift(tag), lifted, at: at)
            }
            return lifted
        }
    }

    /// Reconstruct the authored output type for its existing @Outputs handler.
    /// The caller invokes this only under the matching ordinary output tag.
    func authoredOutput(_ message: Expr, as source: ModelType.Enumeration, tag: Int, at: SourceSpan) throws(Refusal) -> Expr {
        guard let outputs, source.cases.indices.contains(tag), outputs.cases.indices.contains(tag),
              source.cases[tag] == outputs.cases[tag] else {
            throw Refusal(message: "The linked message does not belong to the authored output.", span: at)
        }
        return try build(at) { () throws(Expr.Malformed) -> Expr in
            let payload = try source.payload(tag).indices.map { (index: Int) throws(Expr.Malformed) in
                try Expr.caseField(message, tag, index, at: at)
            }
            return try Expr.enumCase(source, tag, values: payload, at: at)
        }
    }

    /// Append to the actual queue. The scheduler's existing room checks govern
    /// admission of the whole statement sequence.
    static func enqueue(_ value: Expr, to service: Held, queue: FieldID, at: SourceSpan) throws(Refusal) -> Stmt {
        try build(at) { () throws(Expr.Malformed) -> Stmt in
            let list = try service.queue(queue, type: .array(value.type), at: at)
            let appended = try Expr.apply(.arrayAppending, [list, value], at: at)
            return try service.writing(appended, to: queue, at: at)
        }
    }

    struct Recipient {
        let operation: String
        let site: Int
        let callSite: Int
        /// Generated from the checked process and route, for the identity
        /// encoded in this exact request. It must validate the live wait.
        let resume: (Expr, [Expr]) throws(Refusal) -> [Stmt]
    }

    /// Dispatch a return by the action tag and original site. Each callback
    /// receives its typed payload and only that site's dynamic identity.
    func dispatch(_ message: Expr, recipients: [Recipient], otherwise: [Stmt], at: SourceSpan) throws(Refusal) -> [Stmt] {
        var fallback = otherwise
        for action in requests.reversed() {
            guard let tag = returns[action] else { continue }
            let operation = inputs.cases[action].name
            let matches = recipients.filter { $0.operation == operation }
            let caller = try build(at) { () throws(Expr.Malformed) -> Expr in try Expr.caseField(message, tag, 1, at: at) }
            let value = try build(at) { () throws(Expr.Malformed) -> Expr in try Expr.caseField(message, tag, 0, at: at) }
            var routed: [Stmt] = [.assertion(.bool(false, at: at), at)]
            for recipient in matches.reversed() {
                guard address.cases.indices.contains(recipient.site) else {
                    throw Refusal(message: "The call site is outside the service's checked address domain.", span: at)
                }
                let identity = try build(at) { () throws(Expr.Malformed) -> [Expr] in
                    try address.payload(recipient.site).indices.map { (index: Int) throws(Expr.Malformed) in
                        try Expr.caseField(caller, recipient.site, index, at: at)
                    }
                }
                let matched = try build(at) { () throws(Expr.Malformed) -> Expr in
                    let tag = try Expr.isCase(caller, recipient.site, at: at)
                    let sameSite = try Expr.apply(.equal, [identity[0], .int(recipient.callSite, at: at)], at: at)
                    return try .conditional(tag, sameSite, .bool(false, at: at), at: at)
                }
                let resume = try recipient.resume(value, identity)
                routed = [.branch(matched, then: resume, else: routed, at)]
            }
            let returned = try build(at) { () throws(Expr.Malformed) -> Expr in try Expr.isCase(message, tag, at: at) }
            fallback = [.branch(returned, then: routed, else: fallback, at)]
        }
        return fallback
    }

    /// Mark still queued requests and replies for a removed caller. The
    /// service's accepted effects and FIFO positions are untouched.
    func retiring(_ message: Expr, role: String, copy: Expr, at: SourceSpan) throws(Refusal) -> Expr {
        guard case .enumeration(let messages) = message.type else { return message }
        let sites = address.cases.indices.filter { index in
            let route = address.cases[index]
            return route.name.hasPrefix(role + ".") && route.fields.contains { $0.name == "copy" && $0.type == copy.type }
        }
        guard !sites.isEmpty else { return message }
        return try build(at) { () throws(Expr.Malformed) -> Expr in
            var updated = message
            for index in messages.cases.indices.reversed() {
                guard let callerField = messages.cases[index].fields.firstIndex(where: { $0.name == "_caller" }) else { continue }
                let caller = try Expr.caseField(message, index, callerField, at: at)
                var retired = caller
                for site in sites.reversed() {
                    let fields = address.cases[site].fields
                    guard let key = fields.firstIndex(where: { $0.name == "copy" }),
                          let flag = fields.firstIndex(where: { $0.name == "retired" }) else { continue }
                    let identity = try Expr.caseField(caller, site, key, at: at)
                    let equal = try Expr.apply(.equal, [identity, copy], at: at)
                    let payload = try fields.indices.map { field throws(Expr.Malformed) -> Expr in
                        field == flag ? .bool(true, at: at) : try .caseField(caller, site, field, at: at)
                    }
                    let marked = try Expr.enumCase(address, site, values: payload, at: at)
                    let candidate = try Expr.conditional(equal, marked, retired, at: at)
                    retired = try .conditional(.isCase(caller, site, at: at), candidate, retired, at: at)
                }
                let payload = try messages.payload(index).indices.map { field throws(Expr.Malformed) -> Expr in
                    field == callerField ? retired : try .caseField(message, index, field, at: at)
                }
                let changed = try Expr.enumCase(messages, index, values: payload, at: at)
                updated = try .conditional(.isCase(message, index, at: at), changed, updated, at: at)
            }
            return updated
        }
    }

    /// One location in a composed snapshot. Each index was resolved in the
    /// checked member and process layout. Dynamic keys come from the recipient.
    struct Location {
        enum Selector {
            case property(Int)
            case copy(Expr)
        }

        let field: FieldID
        let type: ModelType
        let path: [Selector]

        func read(at: SourceSpan) throws(Expr.Malformed) -> Expr {
            var value = Expr.field(field, type, at: at)
            for selector in path {
                switch selector {
                case .property(let index): value = try .recordField(value, index, at: at)
                case .copy(let key): value = try .apply(.dictValue, [value, key], at: at)
                }
            }
            return value
        }

        func write(_ value: Expr, at: SourceSpan) throws(Expr.Malformed) -> Stmt {
            func replacing(_ base: Expr, _ selectors: ArraySlice<Selector>) throws(Expr.Malformed) -> Expr {
                guard let first = selectors.first else { return value }
                switch first {
                case .property(let index):
                    let old = try Expr.recordField(base, index, at: at)
                    return try .recordWith(base, index, replacing(old, selectors.dropFirst()), at: at)
                case .copy(let key):
                    let old = try Expr.apply(.dictValue, [base, key], at: at)
                    return try .apply(.dictSetting, [base, key, replacing(old, selectors.dropFirst())], at: at)
                }
            }
            return .assign(field, try replacing(.field(field, type, at: at), path[...]), at)
        }
    }

    /// The delivery is its own turn: require the checked waiting position,
    /// store the result and enable the exact continuation. It does not execute
    /// the resumed authored statements.
    static func resume(
        value: Expr, position: Location, waiting: Expr, continuation: Expr, result: Location, at: SourceSpan
    ) throws(Refusal) -> [Stmt] {
        try build(at) { () throws(Expr.Malformed) -> [Stmt] in
            let current = try position.read(at: at)
            let slot = try result.read(at: at)
            let stored: Expr
            if slot.type == value.type {
                stored = value
            } else {
                stored = try .apply(.optionalSome, [value], at: at)
            }
            return [
                .assertion(try .apply(.equal, [current, waiting], at: at), at),
                try result.write(stored, at: at),
                try position.write(continuation, at: at)
            ]
        }
    }

    private static func build<T>(_ at: SourceSpan, _ body: () throws(Expr.Malformed) -> T) throws(Refusal) -> T {
        do { return try body() } catch {
            throw Refusal(message: "Could not construct a checked linked delivery: \(error.description).", span: at)
        }
    }

    private func build<T>(_ at: SourceSpan, _ body: () throws(Expr.Malformed) -> T) throws(Refusal) -> T {
        try Self.build(at, body)
    }
}
