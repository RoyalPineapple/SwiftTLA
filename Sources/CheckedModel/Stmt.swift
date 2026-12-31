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

    public var span: SourceSpan {
        switch self {
        case .when(_, let span), .assertion(_, let span), .assign(_, _, let span), .local(_, _, let span),
            .pick(_, _, let span), .request(_, _, let span), .send(_, _, let span), .branch(_, _, _, let span): span
        }
    }
}

extension Stmt {
    /// A later statement may be reached through both arms of a checked process decision.
    package var assertionSites: Set<SourceSpan> {
        switch self {
        case .assertion(_, let span): [span]
        case .branch(_, let yes, let no, _): Set((yes + no).flatMap(\.assertionSites))
        case .assign, .send, .local, .when, .pick, .request: []
        }
    }
}

/// Where a step puts a message: a linked requirement that its owner resolves to a mailbox, or a queue in the state
/// (a field, and the path through records to the queue inside it).
public enum MessageDestination: Hashable, Sendable, Codable {
    case requirement(String)
    case queue(FieldID, path: [Int])
    /// Outputs of one case on the model's own outputs field. Only a handler's response row keeps the case, so that the
    /// holder can charge each output for its own handler; every other count reads it as `queue(field, path: [])`.
    case output(FieldID, case: Int)

    /// The queue this destination adds to, with an output's case dropped.
    package var queue: Self {
        if case .output(let field, _) = self { return .queue(field, path: []) }
        return self
    }
}

/// Outstanding events plus the already routed sends of the owner below them.
/// Save the price at the same choice that selected their delivery.
package struct MessageDemand: Hashable, Sendable, Codable {
    /// Outputs of any case, each charged at the receiver's handler for its most costly case.
    package var copies: Int
    /// Outputs whose case is known, by case: each is charged at the receiver's handler for that case.
    package var cases: [Int: Int]
    package var queues: [MessageDestination: Int]

    package init(copies: Int = 0, cases: [Int: Int] = [:], queues: [MessageDestination: Int] = [:]) {
        self.copies = copies
        self.cases = cases
        self.queues = queues
    }

    package mutating func add(_ next: Self) {
        copies = Stmt.reserving(copies, rate: next.copies)
        cases.merge(next.cases) { Stmt.reserving($0, rate: $1) }
        queues.merge(next.queues) { Stmt.reserving($0, rate: $1) }
    }

    /// Either demand, never both. Outputs by case stay by case only when one side's cases cover the other's: two
    /// alternatives that say different cases become that many outputs of any case, or the join would charge both.
    package func joining(_ other: Self) -> Self {
        let queues = queues.merging(other.queues, uniquingKeysWith: max)
        let cases = cases.merging(other.cases, uniquingKeysWith: max)
        if (cases == self.cases && copies >= other.copies) || (cases == other.cases && other.copies >= copies) {
            return Self(copies: max(copies, other.copies), cases: cases, queues: queues)
        }
        let total = { (demand: Self) in demand.cases.values.reduce(demand.copies) { Stmt.reserving($0, rate: $1) } }
        return Self(copies: max(total(self), total(other)), queues: queues)
    }

    /// The messages this demand adds once `receiver`'s outputs are charged at its response rows.
    /// Without a row for the receiver, outputs that leave through `outputs` are unbounded.
    package func priced(_ receiver: String, in responses: [String: [MessageDestination: Int]],
                        outputs: FieldID? = nil) -> [MessageDestination: Int] {
        var totals = queues
        func charge(_ row: [MessageDestination: Int], _ count: Int) {
            for (destination, unit) in row {
                totals[destination] = Stmt.reserving(totals[destination, default: 0], rate: unit, copies: count)
            }
        }
        if let row = Stmt.responseRow(receiver, in: responses) {
            charge(row, copies)
            for (said, count) in cases {
                if let row = Stmt.responseRow(Stmt.responseKey(receiver, said: said), in: responses) { charge(row, count) }
            }
        } else if let outputs, copies != 0 || cases.values.contains(where: { $0 != 0 }) {
            totals[.queue(outputs, path: [])] = Int(Int32.max)
        }
        return totals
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
    /// directed reply's queue. A synchronous call has no such queue. A lowered delivery already contains
    /// its reply append.
    ///
    /// The resolver can ignore ordinary array fields and diagnose an unbound requirement at its source.
    package func mostMessages<Destination: Hashable, Failure: Error>(
        throughCopies: Bool = false, replyTo outbox: Destination? = nil,
        outputs: FieldID? = nil, responses: [String: [MessageDestination: Int]] = [:],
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
                                     responses: [String: [MessageDestination: Int]] = [:]) -> [MessageDestination: Int] {
        mostMessages(in: body, throughCopies: throughCopies, responses: responses) { destination, _ in destination }
    }

    /// The response row of `role`: its handler for one output case (`role#case`) when the reader wrote one, otherwise
    /// its handler for any output.
    package static func responseRow(_ role: String, in responses: [String: [MessageDestination: Int]]) -> [MessageDestination: Int]? {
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
    /// The rows keep the case of each output said on `outputs` (`MessageDestination.output`).
    package static func responseBounds(handlers: [String: [Stmt]], destinations: Set<MessageDestination>,
                                       bindings: [String: String] = [:], outputs: FieldID? = nil) -> [String: [MessageDestination: Int]] {
        var rates = handlers.mapValues { _ in [MessageDestination: Int]() }
        func evaluate(_ rates: [String: [MessageDestination: Int]]) -> [String: [MessageDestination: Int]] {
            handlers.mapValues { body in
                mostMessages(in: body, throughCopies: true, outputCases: outputs, responses: rates) { target, _ in
                    guard destinations.contains(target.queue) else { return nil }
                    if case .requirement(let role) = target, let physical = bindings[role] {
                        return .requirement(physical)
                    }
                    return target
                }
            }
        }
        for round in 0...handlers.count {
            let next = evaluate(rates)
            if next == rates { return rates }
            if round == handlers.count {
                for (role, bound) in next {
                    for (target, count) in bound where rates[role]?[target, default: 0] != count {
                        rates[role]?[target] = Int(Int32.max)
                    }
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

    /// Alternatives: the larger count per queue. Outputs by case (only in response rows) stay by case when one side's
    /// cases cover the other's; otherwise each side's outputs on that field count as outputs of any case, so that two
    /// arms that say different cases are not charged both.
    private static func joining<Destination: Hashable>(_ left: [Destination: Int], _ right: [Destination: Int]) -> [Destination: Int] {
        var joined = left.merging(right, uniquingKeysWith: max)
        guard let left = left as? [MessageDestination: Int], let right = right as? [MessageDestination: Int] else { return joined }
        func cases(_ row: [MessageDestination: Int], _ field: FieldID) -> [Int: Int] {
            var found: [Int: Int] = [:]
            for (destination, count) in row {
                if case .output(field, let said) = destination { found[said] = count }
            }
            return found
        }
        var fields: Set<FieldID> = []
        for case .output(let field, case: _) in joined.keys.compactMap({ $0 as? MessageDestination }) { fields.insert(field) }
        for field in fields {
            let (mine, theirs) = (cases(left, field), cases(right, field))
            let both = mine.merging(theirs, uniquingKeysWith: max)
            let (anyMine, anyTheirs) = (left[.queue(field, path: [])] ?? 0, right[.queue(field, path: [])] ?? 0)
            if (both == mine && anyMine >= anyTheirs) || (both == theirs && anyTheirs >= anyMine) { continue }
            guard let any = MessageDestination.queue(field, path: []) as? Destination else { continue }
            func total(_ row: [MessageDestination: Int], _ said: [Int: Int]) -> Int {
                said.values.reduce(row[.queue(field, path: [])] ?? 0) { reserving($0, rate: $1) }
            }
            for said in both.keys { if let key = MessageDestination.output(field, case: said) as? Destination { joined[key] = nil } }
            joined[any] = max(total(left, mine), total(right, theirs))
        }
        return joined
    }

    /// Sends in sequence add up. Alternatives take the larger count per resolved queue.
    /// With `outputCases`, an output said on that field keeps its case; otherwise every output counts on its queue.
    fileprivate static func mostMessages<Destination: Hashable, Failure: Error>(
        in body: [Stmt], throughCopies: Bool, outputs: FieldID? = nil, outputCases: FieldID? = nil,
        responses: [String: [MessageDestination: Int]] = [:],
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
                    let kept = if case .output(let field, _) = destination, field == outputCases { destination } else { destination.queue }
                    if let target = try resolve(kept, at) {
                        most[target] = reserving(most[target, default: 0], rate: count)
                    }
                }
            case .assign(let field, let value, _):
                if value.reservation == .covered { continue }
                most.merge(try value.appends(to: field, at: [], throughCopies: throughCopies, outputCases: outputCases, resolving: resolve),
                    uniquingKeysWith: { reserving($0, rate: $1) })
            case .branch(_, let yes, let no, _):
                let left = try mostMessages(in: yes, throughCopies: throughCopies, outputs: outputs, outputCases: outputCases,
                                            responses: responses, resolving: resolve)
                let right = try mostMessages(in: no, throughCopies: throughCopies, outputs: outputs, outputCases: outputCases,
                                             responses: responses, resolving: resolve)
                most.merge(joining(left, right), uniquingKeysWith: { reserving($0, rate: $1) })
            case .when, .assertion, .pick, .request:
                break
            }
        }
        return most
    }
}

extension Expr {
    /// The most messages this value, written to `field`, appends to each queue inside it at `path` and below.
    fileprivate func appends<Destination: Hashable, Failure: Error>(
        to field: FieldID, at path: [Int], throughCopies: Bool, outputCases: FieldID? = nil,
        resolving resolve: (MessageDestination, SourceSpan) throws(Failure) -> Destination?
    ) throws(Failure) -> [Destination: Int] {
        func inner(_ value: Expr, _ path: [Int]) throws(Failure) -> [Destination: Int] {
            try value.appends(to: field, at: path, throughCopies: throughCopies, outputCases: outputCases, resolving: resolve)
        }
        switch kind {
        case .apply(.arrayAppending, let operands) where operands.count == 2:
            var counts = try inner(operands[0], path)
            var destination = MessageDestination.queue(field, path: path)
            if field == outputCases, path.isEmpty, case .enumCase(let said, _) = operands[1].kind { destination = .output(field, case: said) }
            if let target = try resolve(destination, span) { counts[target, default: 0] += 1 }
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
        try data.encode(copies)
        try data.encode(cases.sorted { $0.key < $1.key }.flatMap { [$0.key, $0.value] })
        func rank(_ destination: MessageDestination) -> Int {
            switch destination {
            case .requirement: 0
            case .queue: 1
            case .output: 2
            }
        }
        let destinations = queues.keys.sorted { a, b in
            switch (a, b) {
            case (.requirement(let x), .requirement(let y)): x < y
            case (.queue(let x, let p), .queue(let y, let q)): x == y ? p.lexicographicallyPrecedes(q) : x < y
            case (.output(let x, let c), .output(let y, let d)): x == y ? c < d : x < y
            default: rank(a) < rank(b)
            }
        }
        for destination in destinations {
            try data.encode(destination)
            try data.encode(queues[destination])
        }
    }

    package init(from decoder: any Decoder) throws {
        var data = try decoder.unkeyedContainer()
        self.init(copies: try data.decode(Int.self))
        let pairs = try data.decode([Int].self)
        for index in stride(from: 0, to: pairs.count - 1, by: 2) { cases[pairs[index]] = pairs[index + 1] }
        while !data.isAtEnd {
            let destination = try data.decode(MessageDestination.self)
            queues[destination] = try data.decode(Int.self)
        }
    }
}
