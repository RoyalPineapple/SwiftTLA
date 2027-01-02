/// One statement of an action body, in the order the author wrote it.
///
/// The body keeps Swift's meaning: statements run in order and a later one sees an earlier
/// assignment. Turning a body into one TLA+ action is the export's job, not the gate's.
public indirect enum Stmt: Hashable, Sendable, Codable {
    /// `try #when(condition)`: the action is not possible unless the condition holds.
    case when(Expr, SourceSpan)
    /// `assert(condition)` is a safety check at this point, including after an assignment.
    case assertion(Expr, SourceSpan)
    /// `field = value`. A compound assignment such as `count += 1` arrives as this, with the
    /// value spelled out, which is what Swift means by it.
    case assign(FieldID, Expr, SourceSpan)
    /// A one-way send to a required linked member. Its enclosing owner resolves
    /// the named requirement to the physical inbox before exporting the model.
    case send(String, Expr, SourceSpan)
    /// `let name = try #oneOf(values)`. Each member continues the body once.
    case pick(LocalID, Expr, SourceSpan)
    /// `let name = service.request(...)`: a request on a `@Service` property that the service answers inside the step.
    /// A check reads it as `pick`: each of the replies continues the body. A running model takes the gateway's reply.
    /// A request that replies with nothing has no name and no replies, and changes nothing a check sees; no refusal may
    /// follow it, since the service already did what was asked.
    case request(LocalID?, Expr?, SourceSpan)
    /// `let name = value`.
    case local(LocalID, Expr, SourceSpan)
    /// `if condition { ... } else { ... }`.
    case branch(Expr, then: [Stmt], else: [Stmt], SourceSpan)
    /// The rest of the action, from a statement the gate cannot translate to TLA+. It always ends the body. The check
    /// runs it as the author's compiled Swift; the export reads what it does from the check's results, by the state
    /// and arguments before the action.
    case untranslated(Untranslated)

    public var span: SourceSpan {
        switch self {
        case .when(_, let span), .assertion(_, let span), .assign(_, _, let span), .local(_, _, let span),
            .pick(_, _, let span), .request(_, _, let span), .send(_, _, let span), .branch(_, _, _, let span): span
        case .untranslated(let rest): rest.span
        }
    }
}

/// Swift that runs but is not translated: its text, for the model's identity and the export's comment, and where it
/// starts.
public struct Untranslated: Hashable, Sendable, Codable {
    public let source: String
    public let span: SourceSpan
    /// Every field and argument, read as it stands before the action: the Swift may read any of them.
    public let reads: [Expr]
    /// The fields the Swift assigns, found from its syntax: an assignment's target, a mutating call's receiver, an
    /// `&` argument. A value type keeps a write inside the stored property it starts from.
    public let writes: Set<Int>
    public init(source: String, span: SourceSpan, reads: [Expr], writes: Set<Int>) {
        self.source = source
        self.span = span
        self.reads = reads
        self.writes = writes
    }
}

extension Stmt {
    /// A later statement may be reached through both arms of a checked process decision.
    package var assertionSites: Set<SourceSpan> {
        switch self {
        case .assertion(_, let span): [span]
        case .branch(_, let yes, let no, _): Set((yes + no).flatMap(\.assertionSites))
        case .assign, .send, .local, .when, .pick, .request, .untranslated: []
        }
    }
}

/// Where a step puts a message: a linked requirement that its owner resolves to a mailbox, or a queue in the state
/// (a field, and the path through records to the queue inside it).
public enum MessageDestination: Hashable, Sendable, Codable {
    case requirement(String)
    case queue(FieldID, path: [Int])
}

/// Outstanding events plus the already routed sends of the owner below them.
/// Save the price at the same choice that selected their delivery.
package struct MessageDemand: Hashable, Sendable, Codable {
    /// The receiver's outputs still to be handled, path by path.
    package var outputs: OutputCounts
    package var queues: [MessageDestination: Int]

    package init(outputs: OutputCounts = .none, queues: [MessageDestination: Int] = [:]) {
        self.outputs = outputs
        self.queues = queues
    }

    package mutating func add(_ next: Self) {
        outputs = outputs.then(next.outputs)
        queues.merge(next.queues) { Stmt.reserving($0, rate: $1) }
    }

    package func joining(_ other: Self) -> Self {
        Self(outputs: outputs.or(other.outputs), queues: queues.merging(other.queues, uniquingKeysWith: max))
    }

    /// The most messages on each queue once `receiver`'s handlers answer its outputs: each path is charged at the
    /// handler for each output's case, and the dearest path counts. Without a row for the receiver, outputs that
    /// leave through `outputs` are unbounded.
    package func priced(_ receiver: String, in responses: [String: ResponseRow], outputs field: FieldID? = nil) -> [MessageDestination: Int] {
        guard let row = Stmt.responseRow(receiver, in: responses) else {
            var totals = queues
            if let field, !outputs.isNone { totals[.queue(field, path: [])] = Int(Int32.max) }
            return totals
        }
        var most: [MessageDestination: Int] = [:]
        for path in outputs.paths {
            var totals = queues
            func charge(_ handler: ResponseRow, _ count: Int) {
                for (destination, unit) in handler.queues {
                    totals[destination] = Stmt.reserving(totals[destination, default: 0], rate: unit, copies: count)
                }
            }
            charge(row, path.any)
            for (said, count) in path.cases {
                charge(Stmt.responseRow(Stmt.responseKey(receiver, said: said), in: responses) ?? row, count)
            }
            most.merge(totals, uniquingKeysWith: max)
        }
        return most
    }

    /// The outputs `receiver`'s handlers say again on their own model's outputs field, path by path; nil without a
    /// row for the receiver.
    package func answered(_ receiver: String, in responses: [String: ResponseRow]) -> OutputCounts? {
        guard let row = Stmt.responseRow(receiver, in: responses) else { return nil }
        var answers: OutputCounts?
        for path in outputs.paths {
            var said = row.outputs.repeated(path.any)
            for (case_, count) in path.cases.sorted(by: { $0.key < $1.key }) {
                let handler = Stmt.responseRow(Stmt.responseKey(receiver, said: case_), in: responses) ?? row
                said = said.then(handler.outputs.repeated(count))
            }
            answers = answers?.or(said) ?? said
        }
        return answers ?? OutputCounts.none
    }
}

/// Reservation before one admitted operation. Port zero is the holder's ordinary output.
/// Directed replies and linked sends retain their own destinations, including aliases.
/// Only the full reader can construct these facts, before removing the transient effects field.
package struct OperationEffects: Sendable {
    package struct Ports: Equatable, Sendable {
        package let outputs: Int
        package let links: [String: Int]
        /// Box indices from the owner to each nested scalar receiver.
        package let nested: [[Int]: Int]

        func joining(_ other: Self) -> Self {
            Self(outputs: max(outputs, other.outputs), links: links.merging(other.links, uniquingKeysWith: max),
                 nested: nested.merging(other.nested, uniquingKeysWith: max))
        }
    }

    package struct Turn: Hashable, Sendable {
        package let roles: [String]
        package let boxes: [Int]
        package let number: Int
        package let input: Int?

        package init(roles: [String], boxes: [Int], number: Int, input: Int? = nil) {
            self.roles = roles
            self.boxes = boxes
            self.number = number
            self.input = input
        }
    }

    package let destinations: Set<String>
    /// The owner's checked physical rows also account for retained events
    /// and replies. A dropped payload is evaluated but occupies no slot.
    package let outboxes: [String]
    package let operations: [String: Ports]
    package let turns: [Turn: Ports]
    /// Action identity survives carrying even when the child owns a queue.
    /// Copy IDs affect which instance runs, never its checked declaration.
    package let sites: [Int: Turn]
    package let network: [Turn: Ports]?
    package let hasMembers: Bool

    package init?(_ model: Model, outputs: FieldID?, routes: [MessageDestination: String],
                  outboxes: [FieldID: String], nested: [MessageDestination: [Int]] = [:], withoutInbox: Set<String>, messages: [[MessageDestination: Int]], networkSites: [Int: Turn]? = nil,
                  deliveries: [Int: [[MessageDestination: Int]]] = [:],
                  roles members: [(String, OperationEffects?)] = [], own: Bool = true, pending: [Int: String] = [:]) {
        guard messages.count == model.actions.count else { return nil }
        // A linked sender with no incoming route still occupies a port in the
        // typed declaration. Only a resolved absence proves zero demand.
        let ports = withoutInbox.union(routes.values)
        destinations = ports
        self.outboxes = outboxes.values.sorted()
        let empty = Dictionary(uniqueKeysWithValues: ports.map { ($0, 0) })
        func resolvePorts(_ index: Int, _ most: [MessageDestination: Int]) -> Ports {
            var links = empty
            var held: [[Int]: Int] = [:]
            for (destination, count) in most {
                if let path = nested[destination], count > 0 { held[path] = count }
                if let name = routes[destination] { links[name] = Stmt.reserving(links[name, default: 0], rate: count) }
            }
            // A required service gets the request when its owner binds it. Concrete queues
            // already have the append in the checked body. The reply is reserved by delivery.
            if let requirement = pending[index] {
                links[requirement] = Stmt.reserving(links[requirement, default: 0], rate: 1)
            }
            let published = outputs.map { most[.queue($0, path: []), default: 0] } ?? 0
            return Ports(outputs: published, links: links, nested: held)
        }
        let rows = messages.enumerated().map { resolvePorts($0.offset, $0.element) }
        operations = Dictionary(zip(model.actions.map(\.name.unescapedSwift), rows), uniquingKeysWith: { $0.joining($1) })

        // A leaf lists a bare turn number. A holder's own process lives in
        // box zero even if its only dependency is a supplied link.
        hasMembers = networkSites != nil || !members.isEmpty
        var boxes: [[String]: [Int]] = [[]: own && hasMembers ? [0] : []]
        for (index, member) in members.enumerated() {
            let outer = index + (own ? 1 : 0)
            boxes[[member.0]] = [outer]
            guard let child = member.1 else { continue }
            for turn in child.turns.keys {
                boxes[[member.0] + turn.roles] = [outer] + turn.boxes
            }
        }
        var steps: [Turn: Ports] = [:]
        var indexed: [Int: Turn] = [:]
        var numbers: [[String]: Int] = [:]
        for process in model.processes where !process.linked {
            // A carried position uses the checked field path. The final component is the
            // counter. The enclosing fields name the concrete sequence of owned roles.
            var roles: [String] = []
            if !process.path.isEmpty {
                guard model.fields.indices.contains(process.position.index) else { return nil }
                let root = model.fields[process.position.index]
                roles.append(root.name.unescapedSwift)
                var value = root.type
                for index in process.path.dropLast() {
                    if case .dictionary(_, let element) = value { value = element }
                    guard case .record(let record) = value, record.fields.indices.contains(index) else { return nil }
                    let field = record.fields[index]
                    roles.append(Name.unescaped(field.name))
                    value = field.type
                }
            }
            guard let boxes = boxes[roles] else { return nil }
            for step in process.steps {
                guard rows.indices.contains(step) else { return nil }
                numbers[roles, default: 0] += 1
                let turn = Turn(roles: roles, boxes: boxes, number: numbers[roles, default: 0])
                steps[turn] = rows[step]
                indexed[step] = turn
            }
        }
        turns = steps
        sites = networkSites ?? indexed
        if let networkSites {
            var resolved: [Turn: Ports] = [:]
            for (index, site) in networkSites {
                guard rows.indices.contains(index) else { return nil }
                let variants = deliveries[index]
                for (input, most) in (variants ?? [messages[index]]).enumerated() {
                    let binding = Turn(roles: site.roles, boxes: site.boxes, number: site.number, input: variants == nil ? nil : input)
                    guard resolved[binding] == nil else { return nil }
                    let row = variants == nil ? rows[index] : resolvePorts(index, most)
                    var links = row.links
                    for (field, name) in outboxes {
                        links[name] = most[.queue(field, path: []), default: 0]
                    }
                    // A carried turn checks its own subtree when it is dispatched.
                    let nested = row.nested.filter { $0.key.first.map { $0 + 1 } != site.boxes.first }
                    resolved[binding] = Ports(outputs: row.outputs, links: links, nested: nested)
                }
            }
            network = resolved
        } else {
            network = nil
        }
    }
}

extension Model.Action {
    /// Resolve sends while alternatives are still distinct. For a linked call, the caller supplies the
    /// directed reply's queue. A synchronous call has no such queue. A checked delivery already contains
    /// its reply append.
    ///
    /// The resolver can ignore ordinary array fields and diagnose an unbound requirement at its source.
    package func mostMessages<Destination: Hashable, Failure: Error>(
        throughCopies: Bool = false, replyTo outbox: Destination? = nil,
        outputs: FieldID? = nil, responses: [String: ResponseRow] = [:],
        resolving resolve: (MessageDestination, SourceSpan) throws(Failure) -> Destination?
    ) throws(Failure) -> [Destination: Int] {
        var most = try Stmt.mostMessages(in: body, throughCopies: throughCopies, outputs: outputs, responses: responses,
                                         resolving: resolve)
        if result != nil, let outbox { most[outbox, default: 0] += 1 }
        return most
    }
}

extension Stmt {
    /// Existing room checks and generated send counts use queue paths as written. With
    /// throughCopies, all copies of a linked member count on the dictionary's queue.
    package static func mostMessages(in body: [Stmt], throughCopies: Bool = false,
                                     responses: [String: ResponseRow] = [:]) -> [MessageDestination: Int] {
        mostMessages(in: body, throughCopies: throughCopies, responses: responses) { destination, _ in destination }
    }

    /// The response row of `role`: its handler for one output case (`responseKey`) when the reader wrote one,
    /// otherwise its handler for any output.
    package static func responseRow(_ role: String, in responses: [String: ResponseRow]) -> ResponseRow? {
        if let row = responses[role] { return row }
        guard let mark = role.lastIndex(of: "#") else { return nil }
        return responses[String(role[..<mark])]
    }

    /// The name of `role`'s response row when it is given the output case `said`.
    package static func responseKey(_ role: String, said: Int) -> String { "\(role)#\(said)" }

    /// The public mailbox sentinel is Int32.max. Zero outputs stop a feedback loop
    /// even when the response on the other side has no finite bound.
    package static func reserving(_ current: Int, rate: Int, copies: Int = 1) -> Int {
        let limit = Int(Int32.max)
        if rate == 0 || copies == 0 { return current }
        guard rate < limit, copies <= (limit - current) / rate else { return limit }
        return current + rate * copies
    }

    /// The response equation for a role is its handler on an arbitrary well-typed output.
    /// A finite least solution stabilizes within the length of a simple role path. A
    /// productive recurrence is unbounded on the affected roles only.
    /// Each row also keeps, path by path, the outputs the handler says again on `outputs`.
    package static func responseBounds(handlers: [String: [Stmt]], destinations: Set<MessageDestination>,
                                       bindings: [String: String] = [:], outputs: FieldID? = nil) -> [String: ResponseRow] {
        var rates = handlers.mapValues { _ in ResponseRow() }
        func evaluate(_ rates: [String: ResponseRow]) -> [String: ResponseRow] {
            handlers.mapValues { body in
                let queues = mostMessages(in: body, throughCopies: true, responses: rates) { target, _ -> MessageDestination? in
                    guard destinations.contains(target) else { return nil }
                    if case .requirement(let role) = target, let physical = bindings[role] {
                        return .requirement(physical)
                    }
                    return target
                }
                return ResponseRow(queues: queues, outputs: outputs.map { outputCounts(in: body, on: $0, responses: rates) } ?? .none)
            }
        }
        for round in 0...handlers.count {
            let next = evaluate(rates)
            if next == rates { return rates }
            if round == handlers.count {
                for (role, bound) in next {
                    for (target, count) in bound.queues where rates[role]?.queues[target, default: 0] != count {
                        rates[role]?.queues[target] = Int(Int32.max)
                    }
                    if rates[role]?.outputs != bound.outputs { rates[role]?.outputs = .any(Int(Int32.max)) }
                }
            } else {
                rates = next
            }
        }
        for _ in handlers.indices {
            let next = evaluate(rates)
            if next == rates { break }
            rates = next
        }
        return rates
    }

    /// Sends in sequence add up. Alternatives take the larger count per resolved queue.
    fileprivate static func mostMessages<Destination: Hashable, Failure: Error>(
        in body: [Stmt], throughCopies: Bool, outputs: FieldID? = nil, responses: [String: ResponseRow] = [:],
        resolving resolve: (MessageDestination, SourceSpan) throws(Failure) -> Destination?
    ) throws(Failure) -> [Destination: Int] {
        var most: [Destination: Int] = [:]
        for statement in body {
            switch statement {
            case .send(let requirement, let message, let at):
                if message.reservation == .covered { continue }
                if let target = try resolve(.requirement(requirement), at) { most[target, default: 0] += 1 }
            case .local(_, let value, let at):
                guard case .event(let role, let demand) = value.reservation else { continue }
                for (destination, count) in demand.priced(role, in: responses, outputs: outputs) where count != 0 {
                    if let target = try resolve(destination, at) {
                        most[target] = reserving(most[target, default: 0], rate: count)
                    }
                }
            case .assign(let field, let value, _):
                if value.reservation == .covered { continue }
                most.merge(try value.appends(to: field, at: [], throughCopies: throughCopies, resolving: resolve),
                    uniquingKeysWith: { reserving($0, rate: $1) })
            case .branch(_, let yes, let no, _):
                let left = try mostMessages(in: yes, throughCopies: throughCopies, outputs: outputs, responses: responses, resolving: resolve)
                let right = try mostMessages(in: no, throughCopies: throughCopies, outputs: outputs, responses: responses, resolving: resolve)
                most.merge(left.merging(right, uniquingKeysWith: max), uniquingKeysWith: { reserving($0, rate: $1) })
            case .when, .assertion, .pick, .request, .untranslated:
                break
            }
        }
        return most
    }

    /// The outputs `body` says on the outputs field `field`, path by path: its own appends and those its members'
    /// handlers say again. Sequences add up; the arms of a branch stay apart.
    static func outputCounts(in body: [Stmt], on field: FieldID, responses: [String: ResponseRow]) -> OutputCounts {
        var said = OutputCounts.none
        for statement in body {
            switch statement {
            case .assign(let written, let value, _) where written == field && value.reservation != .covered:
                said = said.then(value.outputCounts)
            case .local(_, let value, _):
                guard case .event(let role, let demand) = value.reservation else { continue }
                said = said.then(demand.answered(role, in: responses) ?? .none)
            case .branch(_, let yes, let no, _):
                said = said.then(outputCounts(in: yes, on: field, responses: responses)
                    .or(outputCounts(in: no, on: field, responses: responses)))
            case .assign, .send, .when, .assertion, .pick, .request, .untranslated:
                break
            }
        }
        return said
    }
}

extension Expr {
    /// The outputs this value, written to an outputs field, adds to it, path by path.
    fileprivate var outputCounts: OutputCounts {
        switch kind {
        case .apply(.arrayAppending, let operands) where operands.count == 2:
            let said: Int? = if case .enumCase(let index, _) = operands[1].kind { index } else { nil }
            return operands[0].outputCounts.then(.one(said))
        case .conditional(_, let yes, let no):
            return yes.outputCounts.or(no.outputCounts)
        case .binding(_, _, let body):
            return body.outputCounts
        default:
            return .none
        }
    }

    /// The most messages this value, written to `field`, appends to each queue inside it at `path` and below.
    fileprivate func appends<Destination: Hashable, Failure: Error>(
        to field: FieldID, at path: [Int], throughCopies: Bool,
        resolving resolve: (MessageDestination, SourceSpan) throws(Failure) -> Destination?
    ) throws(Failure) -> [Destination: Int] {
        func inner(_ value: Expr, _ path: [Int]) throws(Failure) -> [Destination: Int] {
            try value.appends(to: field, at: path, throughCopies: throughCopies, resolving: resolve)
        }
        switch kind {
        case .apply(.arrayAppending, let operands) where operands.count == 2:
            var counts = try inner(operands[0], path)
            if let target = try resolve(.queue(field, path: path), span) { counts[target, default: 0] += 1 }
            return counts
        case .recordWith(let base, let index, let value):
            return try inner(base, path).merging(inner(value, path + [index]), uniquingKeysWith: +)
        case .conditional(_, let yes, let no):
            return try inner(yes, path).merging(inner(no, path), uniquingKeysWith: max)
        // A send to one copy writes that copy's queue back into the copies' dictionary: it counts on the same queue.
        case .apply(.dictSetting, let operands) where throughCopies && operands.count == 3:
            return try inner(operands[0], path).merging(inner(operands[2], path), uniquingKeysWith: +)
        case .binding(_, _, let body):
            return try inner(body, path)
        default:
            return [:]
        }
    }
}

extension MessageDemand {
    /// Codable writes non-string-keyed dictionaries as alternating entries.
    /// Sort them here so repeated builds hash exactly the same bytes.
    package func encode(to encoder: any Encoder) throws {
        var data = encoder.unkeyedContainer()
        try data.encode(outputs.flattened)
        let destinations = queues.keys.sorted { a, b in
            switch (a, b) {
            case (.requirement(let x), .requirement(let y)): x < y
            case (.requirement, .queue): true
            case (.queue, .requirement): false
            case (.queue(let x, let p), .queue(let y, let q)): x == y ? p.lexicographicallyPrecedes(q) : x < y
            }
        }
        for destination in destinations {
            try data.encode(destination)
            try data.encode(queues[destination])
        }
    }

    package init(from decoder: any Decoder) throws {
        var data = try decoder.unkeyedContainer()
        self.init(outputs: OutputCounts(flattened: try data.decode([[Int]].self)))
        while !data.isAtEnd {
            let destination = try data.decode(MessageDestination.self)
            queues[destination] = try data.decode(Int.self)
        }
    }
}
