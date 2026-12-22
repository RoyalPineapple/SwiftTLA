/// Serializable evidence at the local analysis boundary. A payload requires binding
/// to the current checked model before it can be used as evidence in a search.
struct LinkedArchive: Codable, Sendable {
    let keys: [[Field]]
    let starts: [Int]
    let rows: [Row]
    let mapping: [Int]

    init(keys: [TLAStateProjection], graph: LinkedGraph, relation: LinkedRelation) throws {
        guard keys.count == graph.rows.count, Set(keys).count == keys.count,
              relation.defect(in: graph) == nil else { throw LinkedPlanError.invalid }
        self.keys = try keys.map { key in
            try key.entries.map { try Field(name: $0.token.description, value: $0.value) }
        }
        starts = graph.starts.sorted()
        rows = try graph.rows.map(Row.init)
        mapping = relation.mapping
        var originals: [Effect: TransitionEffectObservation] = [:]
        var encoded: [TransitionEffectObservation: Effect] = [:]
        for row in graph.rows {
            for effect in row.observation.queues.flatMap({ $0 }) + row.edges.flatMap({ $0.label.outputs }) {
                let key = try Effect(effect)
                if let original = originals[key], original != effect { throw LinkedPlanError.unsupported }
                if let previous = encoded[effect], previous != key { throw LinkedPlanError.unsupported }
                originals[key] = effect
                encoded[effect] = key
            }
        }
    }

    private func projectedKeys() throws -> [TLAStateProjection] {
        let result = try keys.map { fields in
            try TLAStateProjection(validating: fields.map {
                guard let token = TLAStateProjection.Token(validating: $0.name) else { throw LinkedPlanError.unsupported }
                return .init(token: token, value: $0.value.value)
            })
        }
        guard result.count == rows.count, Set(result).count == result.count else { throw LinkedPlanError.invalid }
        return result
    }

    /// Reuse the relation validator with exact, interned archive identities. These
    /// integer tokens belong exclusively to this validation, never to a machine.
    func validatedProjections() throws -> [TLAStateProjection] {
        let projections = try projectedKeys()
        var identities: [Effect: Int] = [:]
        _ = try restore { effect in
            let id = identities[effect] ?? identities.count
            identities[effect] = id
            return TransitionEffectObservation(id, named: "archive", fields: [OutputField("identity", id)])
        }
        return projections
    }

    private func restore(effect bind: (Effect) throws -> TransitionEffectObservation) throws
        -> (graph: LinkedGraph, relation: LinkedRelation) {
        let concrete = try rows.map { try $0.restore(effect: bind) }
        guard !concrete.isEmpty, !starts.isEmpty, Set(starts).count == starts.count,
              starts.allSatisfy(concrete.indices.contains),
              mapping.count == concrete.count, mapping.allSatisfy(concrete.indices.contains),
              concrete.allSatisfy({ row in row.edges.allSatisfy { concrete.indices.contains($0.target) } })
        else { throw LinkedPlanError.invalid }
        let reachable = try LinkedGraph.reachable(starts: Set(starts), outgoing: concrete.map(\.edges))
        guard reachable.count == concrete.count else { throw LinkedPlanError.invalid }
        let classes = Set(mapping)
        guard classes == Set(0..<classes.count) else { throw LinkedPlanError.invalid }
        var witnesses: [Int: LinkedGraph.Row] = [:]
        for (index, row) in concrete.enumerated() where witnesses[mapping[index]] == nil {
            var quotient = row
            var seen: Set<LinkedGraph.Edge> = []
            quotient.edges = row.edges.map { .init(label: $0.label, target: mapping[$0.target]) }
                .filter { seen.insert($0).inserted }
            witnesses[mapping[index]] = quotient
        }
        let graph = LinkedGraph(starts: Set(starts), rows: concrete, complete: true)
        let relation = LinkedRelation(mapping: mapping, starts: Set(starts.map { mapping[$0] }),
                                      rows: (0..<classes.count).compactMap { witnesses[$0] })
        guard relation.defect(in: graph) == nil else { throw LinkedPlanError.invalid }
        return (graph, relation)
    }

    struct Field: Codable, Hashable, Sendable {
        let name: String
        let value: Value

        init(name: String, value: TLAValue) throws {
            self.name = name
            self.value = try Value(value)
        }
    }

    struct Effect: Codable, Hashable, Sendable {
        struct Argument: Codable, Hashable, Sendable {
            let field: Field
            let type: String
        }

        let name: String
        let copy: Int?
        let address: Address?
        let retirement: [LinkedReturnAddress.Hop]?
        let arguments: [Argument]

        init(_ effect: TransitionEffectObservation) throws {
            name = effect.baseName
            copy = effect.copyNumber
            address = try effect.address.map(Address.init)
            retirement = effect.retirement
            arguments = try effect.arguments.map { argument in
                let type = String(reflecting: Swift.type(of: argument.value))
                guard !type.contains("unknown context"), let value = try? argument.formalValue else {
                    throw LinkedPlanError.unsupported
                }
                return Argument(field: try Field(name: argument.label, value: value), type: type)
            }
        }
    }

    struct Address: Codable, Hashable, Sendable {
        let hops: [LinkedReturnAddress.Hop]
        let family: Value?
        let process: String
        let site: Int
        let service: String
        let operation: String
        let retired: Bool

        init(_ address: LinkedReturnAddress) throws {
            hops = address.hops
            family = try address.family.map(Value.init)
            process = address.process
            site = address.site
            service = address.service
            operation = address.operation
            retired = address.retired
        }
    }

    struct Call: Codable, Hashable, Sendable {
        let name: String
        let arguments: [Value]

        init(_ call: FormalActionCall) throws {
            name = call.name
            arguments = try call.arguments.map(Value.init)
        }

        var restored: FormalActionCall { .init(name: name, arguments: arguments.map(\.value)) }
    }

    struct Edge: Codable, Hashable, Sendable {
        let role: String
        let copy: Int?
        let call: Call
        let inside: Int?
        let outputs: [Effect]
        let target: Int

        init(_ edge: LinkedGraph.Edge) throws {
            role = edge.label.role
            copy = edge.label.copy
            switch edge.label.move {
            case .input(let call):
                self.call = try Call(call)
                inside = nil
            case .inside(let number, let call):
                self.call = try Call(call)
                inside = number
            }
            outputs = try edge.label.outputs.map(Effect.init)
            target = edge.target
        }

        var move: LinkedInteraction.Move { inside.map { .inside($0, call.restored) } ?? .input(call.restored) }

        struct Label: Codable, Hashable, Sendable {
            let role: String
            let copy: Int?
            let call: Call
            let inside: Int?
            let outputs: [Effect]
        }

        var label: Label { .init(role: role, copy: copy, call: call, inside: inside, outputs: outputs) }

        func restore(effect bind: (Effect) throws -> TransitionEffectObservation) throws -> LinkedGraph.Edge {
            let label = LinkedInteraction(role: role, copy: copy, move: move,
                                          outputs: try outputs.map(bind))
            return .init(label: label, target: target)
        }
    }

    struct Row: Codable, Sendable {
        let refused: [Call]
        let failed: [Int]
        let reached: [Int]
        let idle: Bool
        let unfinished: Bool
        let queues: [[Effect]]
        let edges: [Edge]

        init(_ row: LinkedGraph.Row) throws {
            refused = try row.observation.refused.sorted {
                if $0.name != $1.name { return $0.name < $1.name }
                return $0.arguments.lexicographicallyPrecedes($1.arguments)
            }.map(Call.init)
            failed = row.observation.failed.sorted()
            reached = row.observation.reached.sorted()
            idle = row.observation.idle
            unfinished = row.observation.unfinished
            queues = try row.observation.queues.map { try $0.map(Effect.init) }
            edges = try row.edges.map(Edge.init)
        }

        struct Observation: Codable, Hashable, Sendable {
            let refused: [Call]
            let failed: [Int]
            let reached: [Int]
            let idle: Bool
            let unfinished: Bool
            let queues: [[Effect]]
        }

        var observation: Observation { .init(refused: refused, failed: failed, reached: reached, idle: idle, unfinished: unfinished, queues: queues) }

        func restore(effect bind: (Effect) throws -> TransitionEffectObservation) throws -> LinkedGraph.Row {
            let observation = LinkedObservation(refused: Set(refused.map(\.restored)), failed: Set(failed),
                reached: Set(reached), idle: idle, unfinished: unfinished, queues: try queues.map { try $0.map(bind) })
            guard observation.refused.count == refused.count, observation.failed.count == failed.count,
                  observation.reached.count == reached.count else { throw LinkedPlanError.invalid }
            return .init(observation: observation, edges: try edges.map { try $0.restore(effect: bind) })
        }
    }

    /// Use the formal value's existing wire representation. Its unordered
    /// collections need a deterministic ordering before they are written.
    struct Value: Codable, Hashable, Sendable {
        let value: TLAValue

        init(_ value: TLAValue) throws {
            do {
                try TLAStateProjection.validate(value, at: "archive")
            } catch {
                throw LinkedPlanError.unsupported
            }
            self.value = value
        }

        init(from decoder: Decoder) throws {
            try self.init(TLAValue(from: decoder))
        }

        private enum Key: String, CodingKey { case version, tag, elements, fields, mappings }
        private struct RecordEntry: Encodable {
            let key: String
            let value: Value
        }
        private struct FunctionEntry: Encodable {
            let key: Value
            let value: Value
        }

        func encode(to encoder: Encoder) throws {
            switch value {
            case .set(let members):
                var container = encoder.container(keyedBy: Key.self)
                try container.encode(1, forKey: .version)
                try container.encode("set", forKey: .tag)
                try container.encode(try members.sorted().map(Value.init), forKey: .elements)
            case .tuple(let elements):
                var container = encoder.container(keyedBy: Key.self)
                try container.encode(1, forKey: .version)
                try container.encode("tuple", forKey: .tag)
                try container.encode(try elements.map(Value.init), forKey: .elements)
            case .record(let record):
                var container = encoder.container(keyedBy: Key.self)
                try container.encode(1, forKey: .version)
                try container.encode("record", forKey: .tag)
                let fields = try record.fields.map { try RecordEntry(key: $0.name, value: Value($0.value)) }
                try container.encode(fields, forKey: .fields)
            case .function(let function):
                var container = encoder.container(keyedBy: Key.self)
                try container.encode(1, forKey: .version)
                try container.encode("function", forKey: .tag)
                let entries = try function.sorted { $0.key < $1.key }.map {
                    try FunctionEntry(key: Value($0.key), value: Value($0.value))
                }
                try container.encode(entries, forKey: .mappings)
            default:
                try value.encode(to: encoder)
            }
        }
    }
}
