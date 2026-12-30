import Foundation

package enum DiscoveryError: Error, Equatable, Sendable {
    case readOnly
    case fileProtection(errno: Int32)
    case memoryProtection(errno: Int32)
    case rejectedEntry
    case invalidPredecessor
    case invalidRecordedMember(index: Int)
    case invalidRecordedArgument(index: Int)
}

/// A root records its original start ordinal. Every other entry names the admitted
/// predecessor and its physical slot, even while the source row is still open.
struct Discovery: Sendable {
    typealias Predecessor = (source: Int, slot: Int)

    private enum Rows: Sendable {
        case local([Predecessor?])
        case shared(SharedDiscovery.Frozen)
    }

    private let rows: Rows

    init() { rows = .local([]) }
    private init(_ rows: consuming Rows) { self.rows = rows }

    /// The search owns this until publication. With diagnostics enabled the mapped store
    /// itself owns any unmapped suffix; a local predecessor array is used only without it.
    struct Writer: ~Copyable {
        private var local: [Predecessor?] = []
        private var shared: SharedDiscovery?

        init(maximumStates: Int, directory: URL?) {
            if let directory {
                shared = SharedDiscovery(writing: directory, capacity: maximumStates)
            }
        }

        mutating func append(id: Int, source: Int?, slot: Int, occurrence: Int,
                             receipt: @autoclosure () -> Data? = nil) throws {
            if shared != nil {
                let receipt = shared?.acceptsReceipts == true ? receipt() : nil
                try shared?.append(id: id, source: source, slot: slot, occurrence: occurrence, receipt: receipt)
            } else {
                local.append(source.map { ($0, slot) })
            }
        }

        consuming func finish() throws -> Discovery {
            if let shared = consume shared {
                return Discovery(.shared(try shared.finish()))
            }
            return Discovery(.local(local))
        }

        func prefix(endingAt id: Int, root: (Int) -> Bool, edge: (Int, Int, Int) -> Bool) throws -> Trace {
            try Discovery.walk(endingAt: id, root: root, edge: edge) { target in
                if shared != nil { return try Discovery.parent(shared?.entry(target)) }
                guard local.indices.contains(target) else { throw ExplorationError.traceTargetNotReachable }
                return local[target]
            }
        }
    }

    var count: Int {
        switch rows {
        case .local(let local): local.count
        case .shared(let frozen): frozen.count
        }
    }

    func predecessor(_ id: Int) throws -> Predecessor? {
        switch rows {
        case .shared(let frozen):
            return try Self.parent(frozen.entry(id))
        case .local(let local):
            guard local.indices.contains(id) else { throw ExplorationError.traceTargetNotReachable }
            return local[id]
        }
    }

    private static func parent(_ entry: SharedDiscovery.Entry?) throws -> Predecessor? {
        guard let entry else { throw ExplorationError.traceTargetNotReachable }
        return entry.source.map { ($0, entry.slot) }
    }

    func prefix(endingAt id: Int, root: (Int) -> Bool, edge: (Int, Int, Int) -> Bool) throws -> Trace {
        try Self.walk(endingAt: id, root: root, edge: edge) { try predecessor($0) }
    }

    /// Validate the same physical occurrence for a live prefix, a published graph or the original child's receipts.
    private static func walk(endingAt id: Int, root: (Int) -> Bool, edge: (Int, Int, Int) -> Bool,
                             predecessorOf: (Int) throws -> Predecessor?) throws -> Trace {
        var path: [Int] = []
        var edges: [Int] = []
        var target = id
        while true {
            let predecessor = try predecessorOf(target)
            path.append(target + 1)
            guard let (source, slot) = predecessor else { break }
            guard source >= 0, source < target, slot > 0, edge(source, slot, target) else {
                throw DiscoveryError.invalidPredecessor
            }
            edges.append(slot)
            target = source
        }
        guard root(target) else { throw ExplorationError.traceTargetNotReachable }
        return .init(path: Array(path.reversed()), loop: [], edges: Array(edges.reversed()))
    }

    static func recorded(in shared: borrowing SharedDiscovery, source: Int) throws -> Trace {
        try walk(endingAt: source, root: { shared.ancestry($0)?.slot == 0 }, edge: { from, slot, _ in
            guard let parent = shared.ancestry(from) else { return false }
            return parent.slot < slot
        }, predecessorOf: { try parent(shared.ancestry($0)) })
    }
}

/// Process-independent inputs for recovery. Never serialize a Swift object or address.
package struct DiscoveryReceipt: Codable, Sendable {
    package let call: FormalActionCall?
    package let choice: RecordedChoice?
    package let occurrence: Int

    private struct Binding: Codable, Sendable {
        let name: String
        let value: TLAValue
    }

    private let bindings: [Binding]?
    private let parameters: [Binding]?
    // Empty dictionaries carry no information about the check's finite ID pools.
    package let copies: [String: Int]?
    private let digest: Data?

    package var start: TLAStateProjection? { get throws { try Self.projection(bindings) } }
    package var configuration: TLAStateProjection? { get throws { try Self.projection(parameters) } }

    private static func projection(_ fields: [Binding]?) throws -> TLAStateProjection? {
        guard let fields else { return nil }
        return try TLAStateProjection(validating: fields.map { binding in
            guard let token = TLAStateProjection.Token(validating: binding.name) else {
                throw TLAStateProjectionDiagnostic.invalidKey(path: "discovery receipt")
            }
            return .init(token: token, value: binding.value)
        })
    }

    private init(call: FormalActionCall?, choice: RecordedChoice?, occurrence: Int, bindings: [Binding]? = nil, parameters: [Binding]? = nil,
                 copies: [String: Int]? = nil, digest: Data? = nil) {
        self.copies = copies
        self.digest = digest
        self.parameters = parameters
        self.bindings = bindings
        self.call = call
        self.choice = choice
        self.occurrence = occurrence
    }

    static func encode<Machine: StateMachine>(machine: Machine, action: Machine.Action?, occurrence: Int,
                                              choice: RecordedChoice? = nil,
                                              target: Machine.Identity, receipt: TurnReceipt? = nil) -> Data? {
        guard let action else {
            guard occurrence > 0, let start = try? machine.formalProjection(of: machine.snapshot),
                  let configuration = try? machine._recordedConfiguration() else { return nil }
            let parameters = configuration.entries.map { Binding(name: $0.token.description, value: $0.value) }
            let bindings = start.entries.map { Binding(name: $0.token.description, value: $0.value) }
            let bounds = machine.copyBounds
            return try? PropertyListEncoder().encode(Self(call: nil, choice: nil, occurrence: occurrence, bindings: bindings,
                                                          parameters: parameters, copies: bounds.isEmpty ? nil : bounds))
        }
        guard let choice, let call = try? machine.formalCall(for: action),
              let digest = try? DiscoveryDigest.of(machine.formalProjection(of: target), receipt) else { return nil }
        return try? PropertyListEncoder().encode(Self(call: call, choice: choice,
                                                      occurrence: occurrence, digest: digest))
    }

    package func matches<Machine: StateMachine>(_ machine: Machine, receipt: TurnReceipt?) throws -> Bool {
        try digest == DiscoveryDigest.of(machine.formalProjection(of: machine.snapshot), receipt)
    }

    package static func path(in directory: URL, source: Int) throws -> (receipts: [Self], complete: Bool) {
        guard let shared = SharedDiscovery(reading: directory) else { throw ExplorationError.traceTargetNotReachable }
        let path = try Discovery.recorded(in: shared, source: source)
        var prefix: [Self] = []
        for (index, number) in path.path.enumerated() {
            let id = number - 1
            guard let row = shared.ancestry(id), let bytes = shared.receipt(id),
                  let decoded = try? PropertyListDecoder().decode(Self.self, from: bytes),
                  decoded.occurrence == row.occurrence else { break }
            if index == 0 {
                guard decoded.call == nil, decoded.choice == nil, decoded.digest == nil,
                      try decoded.start != nil, try decoded.configuration != nil else { break }
            } else {
                guard decoded.bindings == nil, decoded.parameters == nil, decoded.copies == nil, decoded.call != nil,
                      decoded.choice != nil, decoded.digest?.count == 32 else { break }
            }
            prefix.append(decoded)
        }
        return (prefix, prefix.count == path.path.count)
    }
}

extension FormalActionCall {
    /// An owner may create an absent copy, but only with an ID from the recorded pool.
    @_documentation(visibility: internal)
    public func _recordedMemberID<Model>(_ index: Int, pools: MemberIDPools) throws -> MemberID<Model> {
        let id: MemberID<Model> = try _recordedArgument(index)
        guard id.tlaValue == arguments[index], id.number > 0,
              let count = pools.sizes[ObjectIdentifier(Model.self)], id.number <= count else {
            throw DiscoveryError.invalidRecordedMember(index: index)
        }
        return id
    }

    /// Only the selected action is rebuilt. The typed visitor validates its domain.
    @_documentation(visibility: internal)
    public func _recordedArgument<Value>(_ index: Int) throws -> Value {
        guard arguments.indices.contains(index), let type = Value.self as? any TLAValueType.Type,
              let value = type.init(formalValue: arguments[index]) as? Value else {
            throw DiscoveryError.invalidRecordedArgument(index: index)
        }
        return value
    }
}
