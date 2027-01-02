import SwiftTLACheckedModel

/// Bind an already resolved process invocation to its physical service.
/// The same invocation follows the child if its requirement is forwarded.
struct LinkedCalls {
    struct Route {
        let path: [String]
        let process: String
        /// The root's process layout is read after its fields; its site is in the payload.
        let site: Int?
        let copy: ModelType?
        let family: ModelType?

        var name: String {
            path.isEmpty ? "self" : (path + [process, String(site ?? -1)]).joined(separator: ".")
        }

        func addressCase(index: Int) -> ModelType.Enumeration.Case {
            var fields: [ModelType.Record.Field] = [
                .init(name: "site", type: .int), .init(name: "retired", type: .bool)
            ]
            if let copy { fields.append(.init(name: "copy", type: copy)) }
            if let family { fields.append(.init(name: "family", type: family)) }
            return .init(name: name, text: "caller\(index)", fields: fields)
        }
    }

    static func address(_ routes: [Route]) -> ModelType.Enumeration {
        .init(name: "LinkedReturnAddress", cases: routes.enumerated().map { $0.element.addressCase(index: $0.offset) }, effects: true)
    }

    /// The removal operation stays visible even when the member's write is
    /// carried through a containing record. A forwarded requirement can thus
    /// retire its old recipients at the ancestor that owns the actual queue.
    static func removals(_ value: Expr, path: String) -> [(path: String, key: Expr)] {
        switch value.kind {
        case .apply(.dictRemoving, let parts):
            guard parts.count == 2, case .identifier = parts[1].type else { return [] }
            return [(path, parts[1])]
        case .recordWith(let record, let property, let part):
            guard case .record(let type) = record.type else { return [] }
            return removals(part, path: path + "." + type.fields[property].name)
        default: return []
        }
    }

    /// A process field after containment. Paths are through the original checked records.
    struct Storage {
        let field: FieldID
        var path: [Int] = []
        var copyDepth: Int?

        func carried(by held: Held, at span: SourceSpan) throws(Refusal) -> Storage {
            guard let property = held.member.positions[field.index] else {
                throw Refusal(message: "A process call keeps its state in the member's outputs.", span: span)
            }
            return Storage(field: held.field, path: [property] + path,
                copyDepth: held.copies != nil ? 0 : copyDepth.map { $0 + 1 })
        }

        func location(in scope: Scope, copy: Expr?, family: Expr?) -> LinkedDelivery.Location {
            var selectors: [LinkedDelivery.Location.Selector] = []
            for (index, property) in path.enumerated() {
                if copyDepth == index, let copy { selectors.append(.copy(copy)) }
                selectors.append(.property(property))
            }
            if let family { selectors.append(.copy(family)) }
            return .init(field: field, type: scope.fields[field.index].type, path: selectors)
        }
    }

    struct Invocation {
        var action: Int
        var service: String
        let operation: String
        var arguments: [Expr]
        var path: [String] = []
        let process: String
        let site: Int
        let family: Model.Parameter?
        var copyType: ModelType?
        var position: Storage
        var waiting: Storage
        var result: Storage
        let positions: ModelType.Enumeration
        var completed: [Stmt]
        var otherwise: [Stmt]?
        var absent: [Stmt]?
        let conditional: Bool
        let span: SourceSpan

        var route: Route { .init(path: path, process: process, site: site, copy: copyType, family: family?.type) }

        init(_ call: Model.Process.Plan.Call, turn: Model.Process.Plan.Turn, process: Model.Process, site: Int, action: Int) {
            self.action = action
            service = call.role
            operation = call.sourceOperation
            arguments = call.arguments
            self.process = process.formalName
            self.site = site
            family = process.family
            position = Storage(field: process.position)
            waiting = Storage(field: call.waiting)
            result = Storage(field: call.result)
            positions = process.positions
            completed = turn.completed
            otherwise = turn.otherwise
            absent = turn.absent
            conditional = turn.conditional
            span = call.span
        }

        func carried(by held: Held, action: Int, arguments: [Expr],
                     moving move: ([Stmt]) throws(Refusal) -> [Stmt]) throws(Refusal) -> Self {
            var call = self
            call.action = action
            call.path.insert(held.role, at: 0)
            if let binding = held.bindings[service] { call.service = String(binding.drop(while: { $0 == "$" })) }
            call.copyType = held.copies?.type ?? copyType
            call.position = try position.carried(by: held, at: span)
            call.waiting = try waiting.carried(by: held, at: span)
            call.result = try result.carried(by: held, at: span)
            call.arguments = arguments
            call.completed = try move(completed)
            call.otherwise = try otherwise.map(move)
            call.absent = try absent.map(move)
            return call
        }

        func index(in delivery: LinkedDelivery) throws(Refusal) -> Int {
            guard let index = delivery.address.cases.firstIndex(where: { $0.name == route.name }) else {
                throw Refusal(message: "The service has no checked return route for `\(route.name)`.", span: span)
            }
            return index
        }

        func enqueue(to held: Held) throws(Refusal) -> Stmt {
            guard let queues = held.queues, let inbox = queues.inbox else {
                throw Refusal(message: "The linked call has no service queue.", span: span)
            }
            let delivery = queues.delivery
            var identity: [Expr] = [.int(site, at: span), .bool(false, at: span)]
            if let copyType { identity.append(.parameter(ParameterID(0), copyType, at: span)) }
            if let family { identity.append(.parameter(ParameterID(copyType == nil ? 0 : 1), family.type, at: span)) }
            let message = try delivery.request(operation: operation, arguments: arguments, site: index(in: delivery), identity: identity, at: span)
            return try LinkedDelivery.enqueue(message, to: held, queue: inbox, at: span)
        }

        /// The front return names its exact call site and family member. Delivery
        /// only restores storage and control; no authored business code runs here.
        func deliver(_ value: Expr, identity: [Expr], in scope: Scope) throws(Refusal) -> [Stmt] {
            do throws(Expr.Malformed) {
                let copy = copyType.map { _ in identity[2] }
                let key = family.map { _ in identity[copy == nil ? 2 : 3] }
                let position = position.location(in: scope, copy: copy, family: key)
                let waiting = waiting.location(in: scope, copy: copy, family: key)
                let result = result.location(in: scope, copy: copy, family: key)
                let expected = try Expr.enumCase(positions, site, at: span)
                let stored = try result.read(at: span)
                let payload: Expr
                if stored.type == value.type {
                    payload = value
                } else if stored.type == .array(value.type) {
                    payload = try .arrayLiteral([value], of: value.type, at: span)
                } else {
                    payload = try .apply(.optionalSome, [value], at: span)
                }
                let waitingNow = try waiting.read(at: span)
                let current = try position.read(at: span)
                let atSite = try Expr.apply(.equal, [current, expected], at: span)
                let parameters = [copy, key].compactMap { $0 }
                let move = Move(field: { .field($0, scope.fields[$0.index].type, at: $1) },
                    constant: { .constant($0, scope.constants[$0.index].type, at: $1) },
                    setting: { .setting($0, scope.settings[$0.index].type, at: $1) },
                    parameter: { id, _ in parameters[id.index] }, local: { $0 }, helper: { $0 })
                let yes = completed.map { $0.movingExpressions(move) }
                let continuation: [Stmt]
                if let otherwise {
                    let no = otherwise.map { $0.movingExpressions(move) }
                    if let absent {
                        let nilResult = try Expr.apply(.optionalIsNil, [value], at: span)
                        let unwrapped = try Expr.apply(.optionalUnwrap, [value], at: span)
                        continuation = [.branch(nilResult, then: absent.map { $0.movingExpressions(move) },
                            else: [.branch(unwrapped, then: yes, else: no, span)], span)]
                    } else if conditional {
                        let nilResult = try Expr.apply(.optionalIsNil, [value], at: span)
                        continuation = [.branch(nilResult, then: no, else: yes, span)]
                    } else {
                        continuation = [.branch(value, then: yes, else: no, span)]
                    }
                } else {
                    continuation = yes
                }
                let body: [Stmt] = [.assertion(waitingNow, span), .assertion(atSite, span), try result.write(payload, at: span),
                    try waiting.write(.bool(false, at: span), at: span)] + continuation
                return [.branch(identity[1], then: [], else: body, span)]
            } catch { throw Refusal(message: "The linked return has an inconsistent continuation: \(error.description).", span: span) }
        }
    }
}

extension Held {
    var role: String { name.hasPrefix("$") ? String(name.dropFirst()) : name }
}

private extension Stmt {
    /// A delivery reads the family/copy identity from its message instead of
    /// the send turn's parameters. All other references are already carried.
    func movingExpressions(_ move: Move) -> Self {
        switch self {
        case .when(let test, let at): .when(test.moved(move), at)
        case .assertion(let test, let at): .assertion(test.moved(move), at)
        case .send(let role, let value, let at): .send(role, value.moved(move), at)
        case .assign(let field, let value, let at): .assign(field, value.moved(move), at)
        case .local(let local, let value, let at): .local(local, value.moved(move), at)
        case .pick(let local, let value, let at): .pick(local, value.moved(move), at)
        case .request(let local, let value, let at): .request(local, value?.moved(move), at)
        case .branch(let test, let yes, let no, let at):
            .branch(test.moved(move), then: yes.map { $0.movingExpressions(move) }, else: no.map { $0.movingExpressions(move) }, at)
        // A member never runs untranslated Swift: the gate falls back to it only in a model with no members.
        case .untranslated: self
        }
    }
}
