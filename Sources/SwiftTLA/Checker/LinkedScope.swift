import Foundation

/// A checker may persist evidence. Executing a generated machine never requires a store.
package protocol LinkedReductionStore: Sendable {
    func resolveBatch(keys: [Data?], accept: ([(Int, Data)]) throws -> Set<Int>, build: ([Int]) throws -> [Int: Data]) throws
        -> [(handle: String?, loaded: Bool, bytes: Int)]
    func digest(_ behavior: Data) -> String
}

/// How a linked scope got its classes. When `loaded`, `built` and `partitioned` are all false, the scope reuses the
/// classes that another path in this check holds.
public struct LinkedReductionSummary: Codable, Equatable, Sendable {
    public let handle: String?
    public let behavior: String?
    /// The classes came from the store.
    public let loaded: Bool
    /// This scope ran the discovery its classes came from. Scopes that share one discovery count it once: the first
    /// is built and its siblings are only partitioned.
    public internal(set) var built: Bool
    /// This scope partitioned its classes in this check, from its own discovery or a sibling's.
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
/// The running code names everything the machine executes: the generated Swift, the
/// helpers it calls and the libraries under it. Validated children contribute only
/// what can be observed through their actual interfaces.
struct LinkedScope: Sendable {
    private struct Identity: Encodable {
        let version = 5
        let code: String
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
        guard let code = ReductionIdentity.runningCode, let digest = M._compiledSwiftDigest, !digest.isEmpty,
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
        let identity = Identity(code: code, implementation: digest, configuration: try fields(settings),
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
        try LaneCancellation.check()
        let decoded = try JSONDecoder().decode(Payload.self, from: data)
        let archive = decoded.archive
        guard decoded.key == key, archive.rows.count <= limit, let first = node.starts.first?.base else {
            throw LinkedPlanError.invalid
        }
        if let captured {
            let evidence = try archive.validated().evidence
            let order = try evidence.checkedOrder(graph: captured.graph, keys: captured.keys.map(children.archiveKey))
            return try LinkedSearch.bind(keys: order.map { captured.keys[$0] }, mapping: archive.mapping, evidence: evidence)
        }
        return try archive.rebind(first, node: node, children: children)
    }
}
