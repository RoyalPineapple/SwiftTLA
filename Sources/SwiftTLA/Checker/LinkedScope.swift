import Foundation

/// A checker may persist evidence. Executing a generated machine never requires a store.
package protocol LinkedReductionStore: Sendable {
    func resolveBatch(keys: [Data?], accept: ([(Int, Data)]) throws -> Set<Int>, build: ([Int]) throws -> [Int: Data]) throws
        -> [(handle: String?, loaded: Bool, bytes: Int)]
    func digest(_ behavior: Data) -> String
}

public struct LinkedReductionSummary: Codable, Equatable, Sendable {
    public let handle: String?
    public let behavior: String?
    public let loaded: Bool
    public internal(set) var built: Bool
    public internal(set) var partitioned: Bool
    public let bytes: Int
    /// The local graph before and after this reduction. Its children can already be reduced.
    public let states: Int
    public let edges: Int
    public let classes: Int
    /// Formal operations considered at this boundary. Nil denotes an unrestricted domain.
    public let operations: [String]?

    func attributed(to origin: Bool) -> Self {
        var summary = self
        summary.built = origin && built
        summary.partitioned = origin && partitioned
        return summary
    }
}

extension SystemMemberState {
    func reductionProjection() throws -> TLAStateProjection {
        func project<M: SystemMemberMachine>(_ machine: M) throws -> TLAStateProjection {
            try machine.formalProjection(of: machine.snapshot)
        }
        guard let base else { throw LinkedPlanError.unsupported }
        return try project(base)
    }
}

/// A cache entry describes a local machine, independently of the caller path.
/// The generated digest covers code executed here. Validated children contribute
/// only what can be observed through their actual interfaces.
struct LinkedScope: Sendable {
    private struct Identity: Encodable {
        let version = 4
        let implementation: String
        let configuration: [LinkedArchive.Field]
        let selection: [Int]
        let operations: [String]?
        let discarded: [String]
        let copies: Bool
        let bounds: [String: Int]
        let starts: [Data]
        let children: [Data]
    }

    private struct Payload: Codable {
        let key: Data
        let archive: LinkedArchive
    }

    let key: Data
    private let limit: Int
    private let encoder: JSONEncoder

    init<M: SystemMemberMachine>(node: LinkedNode, machine: M, children: LinkedSearch, limit: Int) throws {
        guard let digest = M._compiledSwiftDigest, !digest.isEmpty,
              let settings = try machine._reductionConfiguration(),
              MemberIDPools.current.sent.isEmpty else { throw LinkedPlanError.unsupported }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        self.encoder = encoder
        self.limit = limit
        func fields(_ projection: TLAStateProjection) throws -> [LinkedArchive.Field] {
            try projection.entries.map { try .init(name: $0.token.description, value: $0.value) }
        }
        let starts = try node.starts.map { state in
            let initial = try state.machine(as: M.self)
            guard machine.hasSameConfiguration(as: initial) else { throw LinkedPlanError.invalid }
            return try encoder.encode(fields(children.archiveKey(children.project(state))))
        }
        let operations = node.route?.operations ?? (machine is any LinkedProvider ? Set(M._inputNames.values) : nil)
        let identity = Identity(implementation: digest, configuration: try fields(settings),
                                selection: node.selection.sorted(), operations: operations?.sorted(),
                                discarded: node.discarded.sorted(), copies: node.copies, bounds: MemberIDPools.current.bounds,
                                starts: Set(starts).sorted { $0.lexicographicallyPrecedes($1) },
                                children: try children.dependencies())
        key = try encoder.encode(identity)
    }

    func encode(_ archive: LinkedArchive) throws -> Data {
        try encoder.encode(Payload(key: key, archive: archive))
    }

    func restore(_ data: Data, node: LinkedNode, children: LinkedSearch, captured: LinkedMaterial? = nil) throws -> LinkedSearch.Table {
        try LinkedPreparation.checkCancellation()
        let decoded = try JSONDecoder().decode(Payload.self, from: data)
        let archive = decoded.archive
        guard decoded.key == key, archive.rows.count <= limit, let first = node.starts.first?.base else {
            throw LinkedPlanError.invalid
        }
        let evidence = try archive.validated()
        if let captured {
            let order = try evidence.checkedOrder(graph: captured.graph, keys: captured.keys.map(children.archiveKey))
            return try LinkedSearch.bind(keys: order.map { captured.keys[$0] }, mapping: archive.mapping, evidence: evidence)
        }
        let projections = evidence.projections
        let keys: [SystemMemberState]
        if first is any LinkedProvider {
            keys = try archive.rebind(node: node, keys: projections, children: children)
        } else {
            keys = try restoreKeys(first, projections)
        }
        guard Set(try node.starts.map(children.project)) == Set(archive.starts.map { keys[$0] }) else {
            throw LinkedPlanError.invalid
        }
        for (index, state) in keys.enumerated() {
            try LinkedPreparation.checkCancellation()
            var observation = try node.observe(state)
            let stored = archive.rows[index]
            observation.refused = Set(stored.refused.map(\.restored))
            let row = try LinkedArchive.Row(.init(observation: observation, edges: []))
            guard row.observation == stored.observation else { throw LinkedPlanError.invalid }
        }
        return try LinkedSearch.bind(keys: keys, mapping: archive.mapping, evidence: evidence)
    }

    private func restoreKeys<M: SystemMemberMachine>(_ first: M, _ states: [TLAStateProjection]) throws -> [SystemMemberState] {
        try states.map { state in
            try LinkedPreparation.checkCancellation()
            guard let restored = try first._restoringReductionState(state),
                  restored.hasSameConfiguration(as: first),
                  try restored.formalProjection(of: restored.snapshot) == state else { throw LinkedPlanError.invalid }
            return SystemMemberState(restored)
        }
    }
}
