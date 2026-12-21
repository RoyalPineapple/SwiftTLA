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

    /// A process field after containment. Paths are through the original checked records.
    struct Storage {
        let field: FieldID
        var path: [Int] = []
        var copyDepth: Int?

        func carried(by held: Held) -> Storage {
            Storage(field: held.field, path: [held.member.positions[field.index]!] + path,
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
        let requestedRole: String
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
        let continuation: Int?
        let span: SourceSpan

        var route: Route { .init(path: path, process: process, site: site, copy: copyType, family: family?.type) }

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

        func carried(by held: Held, action: Int, arguments: [Expr]) -> Self {
            var call = self
            call.action = action
            call.path.insert(held.role, at: 0)
            if let binding = held.bindings[service] { call.service = String(binding.drop(while: { $0 == "$" })) }
            call.copyType = held.copies?.type ?? copyType
            call.position = position.carried(by: held)
            call.waiting = waiting.carried(by: held)
            call.result = result.carried(by: held)
            call.arguments = arguments
            return call
        }

        func index(in delivery: LinkedDelivery) throws(Refusal) -> Int {
            guard let index = delivery.address.cases.firstIndex(where: { $0.name == route.name }) else {
                throw Refusal(message: "The service has no checked return route for `\(route.name)`.", span: span)
            }
            return index
        }

        func enqueue(to held: Held) throws(Refusal) -> Stmt {
            guard let queues = held.queues else {
                throw Refusal(message: "The linked call has no service queue.", span: span)
            }
            let delivery = queues.delivery
            var identity: [Expr] = [.int(site, at: span), .bool(false, at: span)]
            if let copyType { identity.append(.parameter(ParameterID(0), copyType, at: span)) }
            if let family { identity.append(.parameter(ParameterID(copyType == nil ? 0 : 1), family.type, at: span)) }
            let message = try delivery.request(operation: operation, arguments: arguments, site: index(in: delivery), identity: identity, at: span)
            return try LinkedDelivery.enqueue(message, to: held, queue: queues.inbox, at: span)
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
                let next = try Expr.enumCase(positions, continuation ?? positions.cases.count - 1, at: span)
                let stored = try result.read(at: span)
                let payload = stored.type == value.type ? value : try Expr.apply(.optionalSome, [value], at: span)
                let waitingNow = try waiting.read(at: span)
                let current = try position.read(at: span)
                let atSite = try Expr.apply(.equal, [current, expected], at: span)
                let body: [Stmt] = [.assertion(waitingNow, span), .assertion(atSite, span), try result.write(payload, at: span),
                    try waiting.write(.bool(false, at: span), at: span), try position.write(next, at: span)]
                return [.branch(identity[1], then: [], else: body, span)]
            } catch { throw Refusal(message: "The linked return has an inconsistent continuation: \(error.description).", span: span) }
        }
    }
}

extension Held {
    var role: String { name.hasPrefix("$") ? String(name.dropFirst()) : name }
}
