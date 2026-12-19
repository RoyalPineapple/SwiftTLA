// Correct and faulty nodes add vertices to one block DAG. Both published configurations check the logs.
// https://github.com/tlaplus/Examples/tree/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/dag-consensus
import SwiftTLA
import SwiftTLAMacros

@TLAName("Sailfish") @TLAModel
package struct SailfishConsensus {
    package enum Member: CaseIterable, Sendable {
        case n1, n2, n3, n4
    }

    /// The genesis vertex, or the vertex a node adds in a round.
    package enum Vertex: Hashable, Sendable {
        case genesis
        case block(node: Member, round: Int)
    }

    /// A DAG edge from a vertex to one of the vertices it references.
    package struct Edge: Hashable, Sendable {
        package let source: Vertex
        package let target: Vertex
    }

    package let schedule: [Member]

    private(set) package var vs: Set<Vertex>
    private(set) package var es: Set<Edge>
    private(set) package var round: TotalMap<Member, Int>
    private(set) package var log: TotalMap<Member, [Vertex]>

    init(schedule: [Member]) {
        self.schedule = schedule
        vs = Set<Vertex>([Vertex.genesis])
        es = Set<Edge>()
        round = TotalMap(keys: Self.correctMembers(schedule), repeating: 0)
        log = TotalMap(keys: Self.correctMembers(schedule), repeating: [Vertex]())
    }

    static let rounds = 1...5

    var nodes: Set<Member> { Set(schedule) }
    var correct: Set<Member> { Self.correctMembers(schedule) }

    static func correctMembers(_ schedule: [Member]) -> Set<Member> { Set(schedule).subtracting([Member.n1]) }
    var gst: Int { schedule.count == 3 ? 3 : 6 }

    static func vertexRound(_ vertex: Vertex) -> Int {
        switch vertex {
        case .genesis: 0
        case .block(_, let blockRound): blockRound
        }
    }

    /// The nodes that added the given vertices.
    static func authors(_ vertices: Set<Vertex>) -> Set<Member> {
        Set(vertices.compactMap { vertex -> Member? in
            guard case let .block(node, _) = vertex else { return nil }
            return node
        })
    }

    static func leaderVertex(_ round: Int, _ schedule: [Member]) -> Vertex {
        round > 0 ? Vertex.block(node: schedule[(round - 1) % schedule.count], round: round) : Vertex.genesis
    }

    static func children(_ vertex: Vertex, _ edges: Set<Edge>) -> Set<Vertex> {
        Set(edges.filter { edge in edge.source == vertex }.map { edge in edge.target })
    }

    static func quorum(_ members: Set<Member>, _ schedule: [Member]) -> Bool {
        schedule.count == 3 ? members.contains(.n3) && members.count >= 2 : members.count >= 3
    }

    static func noLeaderVoteQuorum(
        _ round: Int, _ node: Member, _ vertices: Set<Vertex>, _ edges: Set<Edge>, _ schedule: [Member]
    ) -> Bool {
        let priorLeader = leaderVertex(round - 1, schedule)
        let votes = vertices.filter { vertex in
            vertexRound(vertex) == round && !children(vertex, edges).contains(priorLeader)
        }
        let voters = authors(votes).union([node])
        return quorum(voters, schedule)
    }

    static func ancestors(_ root: Vertex, _ edges: Set<Edge>) -> Set<Vertex> {
        func above(_ depth: Int) -> Set<Vertex> {
            guard depth != 0 else { return Set([root]) }
            let previous = above(depth - 1)
            return previous.union(Set(edges.filter { edge in previous.contains(edge.source) }.map { edge in edge.target }))
        }
        return above(5)
    }

    static func chosenVertex(_ group: Set<Vertex>) -> Vertex { #choose(from: group) { _ in true } }

    static func orderSet(_ input: Set<Vertex>) -> [Vertex] {
        func order(_ rest: Set<Vertex>) -> [Vertex] {
            guard !rest.isEmpty else { return [] }
            let chosen = chosenVertex(rest)
            return order(rest.subtracting(Set<Vertex>([chosen]))) + [chosen]
        }
        return order(input)
    }

    static func previousLeader(_ vertex: Vertex, _ edges: Set<Edge>, _ schedule: [Member]) -> Vertex {
        let ancestry = ancestors(vertex, edges)
        let earlier = Set((0..<vertexRound(vertex)).filter { candidate in
            ancestry.contains(leaderVertex(candidate, schedule))
        })
        let latest = #choose(from: earlier) { candidate in earlier.allSatisfy { candidate >= $0 } }
        return leaderVertex(latest, schedule)
    }

    static func linearize(_ root: Vertex, _ edges: Set<Edge>, _ schedule: [Member]) -> [Vertex] {
        func walk(_ vertex: Vertex) -> [Vertex] {
            guard vertex != Vertex.genesis else { return [] }
            let previous = previousLeader(vertex, edges, schedule)
            let rest = ancestors(vertex, edges).subtracting(ancestors(previous, edges)).subtracting(Set<Vertex>([vertex]))
            return walk(previous) + orderSet(rest) + [vertex]
        }
        return walk(root)
    }

    @Action mutating func correctNode(@In(\Self.correct) node: Member) throws {
        if round[node] == 0 {
            let vertex = Vertex.block(node: node, round: 1)
            vs.insert(vertex)
            es.insert(Edge(source: vertex, target: Vertex.genesis))
            round[node] = 1
        } else {
            let nextRound = try #oneOf(Self.rounds.filter { candidate in candidate > round[node] })
            let delivered = try #oneOf(Set.all(subsetsOf: vs.filter { vertex in Self.vertexRound(vertex) == nextRound - 1 }))
            let members = Self.authors(delivered)
            let previous = Self.leaderVertex(nextRound - 1, schedule)
            let earlier = Self.leaderVertex(nextRound - 2, schedule)
            let vertex = Vertex.block(node: node, round: nextRound)
            try #when(Self.quorum(members, schedule) && (nextRound < gst || correct.isSubset(of: members)))
            try #when(!delivered.contains(previous) || Self.children(previous, es).contains(earlier)
                || Self.quorum(Self.authors(delivered.filter { item in !Self.children(item, es).contains(earlier) }), schedule))
            try #when(vertex != Self.leaderVertex(nextRound, schedule) || delivered.contains(previous)
                || Self.noLeaderVoteQuorum(nextRound, node, vs, es, schedule))
            if nextRound > 2
                && Self.quorum(Self.authors(delivered.filter { item in Self.children(item, es).contains(earlier) }), schedule) {
                log[node] = Self.linearize(earlier, es, schedule)
            }
            round[node] = nextRound
            vs.insert(vertex)
            es.formUnion(Set(delivered.map { item in Edge(source: vertex, target: item) }))
        }
    }

    @Action mutating func byzantineNode() throws {
        let node = Member.n1
        let nextRound = try #oneOf(Self.rounds)
        let vertex = Vertex.block(node: node, round: nextRound)
        try #when(!vs.contains(vertex))
        if nextRound == 1 {
            vs.insert(vertex)
            es.insert(Edge(source: vertex, target: Vertex.genesis))
        } else {
            let delivered = try #oneOf(Set.all(subsetsOf: vs.filter { item in Self.vertexRound(item) == nextRound - 1 }))
            try #when(Self.quorum(Self.authors(delivered), schedule))
            try #when(vertex != Self.leaderVertex(nextRound, schedule)
                || delivered.contains(Self.leaderVertex(nextRound - 1, schedule))
                || Self.noLeaderVoteQuorum(nextRound, node, vs, es, schedule))
            vs.insert(vertex)
            es.formUnion(Set(delivered.map { item in Edge(source: vertex, target: item) }))
        }
    }

    @TLAName("Terminate") @Action mutating func terminate() throws {
        try #when(correct.allSatisfy { node in round[node] == 5 })
    }

    @Constraint var stateConstraint: Bool {
        correct.allSatisfy { node in (0...5).contains(round[node]) }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        vs.allSatisfy { vertex in
            switch vertex {
            case .genesis: true
            case .block(let node, let blockRound):
                nodes.contains(node) && blockRound > 0
                    && Self.children(vertex, es).allSatisfy { child in Self.vertexRound(child) == blockRound - 1 }
            }
        } && es.allSatisfy { edge in vs.contains(edge.source) && vs.contains(edge.target) }
            && correct.allSatisfy { node in round[node] >= 0 }
    }

    @TLAName("Agreement") @Invariant var agreement: Bool {
        correct.allSatisfy { a in
            correct.allSatisfy { b in
                (0..<log[a].count).allSatisfy { index in index >= log[b].count || log[a][index] == log[b][index] }
            }
        }
    }

    @TLAName("Liveness") @Invariant var liveness: Bool {
        Self.rounds.allSatisfy { r in
            r < gst || schedule[(r - 1) % schedule.count] == Member.n1 || correct.allSatisfy { node in
                round[node] < r + 2 || log[node].contains(Self.leaderVertex(r, schedule))
            }
        }
    }
}

package enum SailfishConsensusChecks {
    package typealias Run = SailfishConsensus.Machine.ValidationScenario

    package static var threeNodes: Run {
        get throws {
            .run("ThreeNodes",
                     configuration: .init(schedule: [.n1, .n2, .n3]),
                     checking: [.TypeOK, .Agreement, .Liveness])
        }
    }

    package static var fourNodes: Run {
        get throws {
            .run("FourNodes",
                     configuration: .init(schedule: [.n1, .n2, .n3, .n4]),
                     checking: [.TypeOK, .Agreement, .Liveness])
        }
    }

    package static var scenarios: [Run] { get throws { try [threeNodes, fourNodes] } }
}
