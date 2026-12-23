// Servers extend and copy logs whose lengths may differ by at most Lag; a view drops the common prefix.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/FiniteMonotonic/MCDistributedReplicatedLog.tla
// The base spec is DistributedReplicatedLog.tla in the same directory. The published configuration is
// MCDistributedReplicatedLog.cfg.

import SwiftTLA
import SwiftTLAMacros

@TLAName("DistributedReplicatedLog") @TLAModel
package struct DistributedReplicatedLogModel {
    package enum Server: CaseIterable {
        case n1, n2, n3
    }

    package enum Value: CaseIterable {
        case v
    }

    @TLAName("Servers") package let servers: Set<Server>
    @TLAName("Values") package let values: Set<Value>
    @TLAName("Lag") package let lag: Int

    @TLAName("cLogs") private(set) package var logs: TotalMap<Server, [Value]>

    init(servers: Set<Server>, values: Set<Value>, lag: Int) {
        self.servers = servers
        self.values = values
        self.lag = lag
        logs = TotalMap(keys: servers, repeating: [])
    }

    // Upstream's `IsFiniteSet` assumptions hold for every Swift `Set`.
    @Assumption var validLag: Bool { lag >= 0 }
    /// MCDistributedReplicatedLog: with one server the view would drop every log.
    @Assumption var severalServers: Bool { servers.count > 1 }

    /// `BoundedSeq(values, bound)`: every sequence of at most `bound` values.
    @TLAName("BoundedSeq") static func sequences(of values: Set<Value>, upTo bound: Int) -> Set<[Value]> {
        guard bound > 0 else { return bound == 0 ? [[]] : [] }
        let shorter = sequences(of: values, upTo: bound - 1)
        let longest = shorter.filter { $0.count == bound - 1 }
        return shorter.union(Set(longest.flatMap { sequence in values.map { sequence + [$0] } }))
    }

    /// `Len(LongestCommonPrefix(Range(cLogs)))`: the length of the longest prefix all logs share.
    func commonPrefixLength() -> Int {
        let lengths = Set(servers.map { logs[$0].count })
        let shortest = #choose(from: lengths) { length in lengths.allSatisfy { length <= $0 } }
        let shared = Set((0...shortest).filter { length in
            Set(servers.map { server in (0..<length).map { logs[server][$0] } }).count == 1
        })
        return #choose(from: shared) { length in shared.allSatisfy { length >= $0 } }
    }

    /// A lagging server copies the next one or more entries from a longer log, more the further it lags.
    @Fair(.each) @TLAName("Copy") @Action mutating func copy(@In(\Self.servers) server: Server) throws {
        let source = try #oneOf(servers)
        let length = logs[server].count
        let missing = logs[source].count - length
        try #when(missing > 0)
        let count = try #oneOf((missing - 1)...missing)
        logs[server].append(contentsOf: (length..<(length + count)).map { logs[source][$0] })
    }

    /// A server with a longest log appends up to as many values as keep every lag within `Lag`.
    @Fair(.each) @TLAName("Extend") @Action mutating func extend(@In(\Self.servers) server: Server) throws {
        let length = logs[server].count
        try #when(logs.values.allSatisfy { $0.count <= length })
        let lengths = Set(servers.map { logs[$0].count })
        let shortest = #choose(from: lengths) { count in lengths.allSatisfy { count <= $0 } }
        let suffix = try #oneOf(Self.sequences(of: values, upTo: lag - (length - shortest)))
        logs[server].append(contentsOf: suffix)
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(logs.keys) == servers && logs.values.allSatisfy { log in log.allSatisfy { values.contains($0) } }
    }

    @TLAName("BoundedLag") @Invariant var boundedLag: Bool {
        logs.values.allSatisfy { log in logs.values.allSatisfy { other in abs(log.count - other.count) <= lag } }
    }

    /// Again and again, the logs of each two servers are equal.
    @TLAName("InSync") @Temporal
    func inSync(@In(\Self.servers) server: Server, @In(\Self.servers) other: Server) -> TemporalProperty {
        .alwaysEventually(logs[server] == logs[other])
    }

    /// MCDistributedReplicatedLog's `DropCommonPrefix`: states that differ only in the shared prefix are one state.
    @TLAName("DropCommonPrefix") @StateView var dropCommonPrefix: TotalMap<Server, [Value]> {
        TotalMap(keys: servers) { server in (commonPrefixLength()..<logs[server].count).map { logs[server][$0] } }
    }
}
