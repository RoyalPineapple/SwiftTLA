// Correct and faulty nodes add vertices to one block DAG. Both published configurations check the logs.
// https://github.com/tlaplus/Examples/tree/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/dag-consensus
import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "Sailfish")
package struct SailfishConsensus {
    package enum Member: CaseIterable, Sendable {
        case n1, n2, n3, n4
    }

    package typealias Coordinate = OneOf<Member, Int>
    package typealias Vertex = [Coordinate]
    package typealias Edge = Pair<Vertex, Vertex>

    @TLADomain(Sequences(of: Set<Member>([.n1, .n2, .n3, .n4]))) package let schedule: [Member]

    private(set) package var vs: Set<Vertex>
    private(set) package var es: Set<Edge>
    private(set) package var round: [Member: Int]
    private(set) package var log: [Member: [Vertex]]

    init(schedule: [Member]) {
        self.schedule = schedule
        vs = Set<Vertex>([Self.genesisVertex()])
        es = Set<Edge>()
        round = Dictionary(uniqueKeysWithValues: Self.correctMembers(schedule).map { node in (node, 0) })
        log = Dictionary(uniqueKeysWithValues: Self.correctMembers(schedule).map { node in (node, [Vertex]()) })
    }

    static let rounds = 1...5
    static func genesisVertex() -> Vertex { [Coordinate]() }

    var nodes: Set<Member> { Set(schedule) }
    var correct: Set<Member> { Self.correctMembers(schedule) }

    static func correctMembers(_ schedule: [Member]) -> Set<Member> { Set(schedule).subtracting(Set([Member.n1])) }
    var gst: Int { schedule.count == 3 ? 3 : 6 }

    static func vertexRound(_ vertex: Vertex) -> Int { vertex.isEmpty ? 0 : vertex[1].secondValue! }

    static func leaderVertex(_ round: Int, _ schedule: [Member]) -> Vertex {
        round > 0 ? [Coordinate.first(schedule[(round - 1) % schedule.count]), Coordinate.second(round)] : genesisVertex()
    }

    static func children(_ vertex: Vertex, _ edges: Set<Edge>) -> Set<Vertex> {
        Set(edges.filter { edge in edge.first == vertex }.map { edge in edge.second })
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
        let voters = Set(votes.map { vertex in vertex[0].firstValue! }).union(Set([node]))
        return quorum(voters, schedule)
    }

    static func ancestors(_ root: Vertex, _ edges: Set<Edge>) -> Set<Vertex> {
        func above(_ depth: Int) -> Set<Vertex> {
            guard depth != 0 else { return Set([root]) }
            let previous = above(depth - 1)
            return previous.union(Set(edges.filter { edge in previous.contains(edge.first) }.map { edge in edge.second }))
        }
        return above(5)
    }

    static func chosenVertex(_ group: Set<Vertex>) -> Vertex { group.first(where: { _ in true })! }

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
        let latest = earlier.first(where: { candidate in earlier.allSatisfy { other in other <= candidate } })!
        return leaderVertex(latest, schedule)
    }

    static func linearize(_ root: Vertex, _ edges: Set<Edge>, _ schedule: [Member]) -> [Vertex] {
        func walk(_ vertex: Vertex) -> [Vertex] {
            guard vertex != genesisVertex() else { return [] }
            let previous = previousLeader(vertex, edges, schedule)
            let rest = ancestors(vertex, edges).subtracting(ancestors(previous, edges)).subtracting(Set<Vertex>([vertex]))
            return walk(previous) + orderSet(rest) + [vertex]
        }
        return walk(root)
    }

    @Action mutating func correctNode(@In(\Self.correct) node: Member) throws {
        if round[node]! == 0 {
            let vertex: Vertex = [Coordinate.first(node), Coordinate.second(1)]
            vs.insert(vertex)
            es.insert(Pair(first: vertex, second: Self.genesisVertex()))
            round[node] = 1
        } else {
            let nextRound = try oneOf(Self.rounds.filter { candidate in candidate > round[node]! })
            let delivered = try oneOf(Set.all(subsetsOf: vs.filter { vertex in Self.vertexRound(vertex) == nextRound - 1 }))
            let members = Set(delivered.map { vertex in vertex[0].firstValue! })
            let previous = Self.leaderVertex(nextRound - 1, schedule)
            let earlier = Self.leaderVertex(nextRound - 2, schedule)
            let vertex: Vertex = [Coordinate.first(node), Coordinate.second(nextRound)]
            try require(Self.quorum(members, schedule) && (nextRound < gst || correct.isSubset(of: members)))
            try require(!delivered.contains(previous) || Self.children(previous, es).contains(earlier)
                || Self.quorum(Set(delivered.filter { item in !Self.children(item, es).contains(earlier) }
                    .map { item in item[0].firstValue! }), schedule))
            try require(vertex != Self.leaderVertex(nextRound, schedule) || delivered.contains(previous)
                || Self.noLeaderVoteQuorum(nextRound, node, vs, es, schedule))
            if nextRound > 2 && Self.quorum(Set(delivered.filter { item in Self.children(item, es).contains(earlier) }
                .map { item in item[0].firstValue! }), schedule) {
                log[node] = Self.linearize(earlier, es, schedule)
            }
            round[node] = nextRound
            vs.insert(vertex)
            es.formUnion(Set(delivered.map { item in Pair(first: vertex, second: item) }))
        }
    }

    @Action mutating func byzantineNode() throws {
        let node = Member.n1
        let nextRound = try oneOf(Self.rounds)
        let vertex: Vertex = [Coordinate.first(node), Coordinate.second(nextRound)]
        try require(!vs.contains(vertex))
        if nextRound == 1 {
            vs.insert(vertex)
            es.insert(Pair(first: vertex, second: Self.genesisVertex()))
        } else {
            let delivered = try oneOf(Set.all(subsetsOf: vs.filter { item in Self.vertexRound(item) == nextRound - 1 }))
            try require(Self.quorum(Set(delivered.map { item in item[0].firstValue! }), schedule))
            try require(vertex != Self.leaderVertex(nextRound, schedule)
                || delivered.contains(Self.leaderVertex(nextRound - 1, schedule))
                || Self.noLeaderVoteQuorum(nextRound, node, vs, es, schedule))
            vs.insert(vertex)
            es.formUnion(Set(delivered.map { item in Pair(first: vertex, second: item) }))
        }
    }

    @TLAName("Terminate") @Action mutating func terminate() throws {
        try require(correct.allSatisfy { node in round[node]! == 5 })
    }

    @Constraint var stateConstraint: Bool {
        correct.allSatisfy { node in (0...5).contains(round[node]!) }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        vs.subtracting(Set([Self.genesisVertex()])).allSatisfy { vertex in
            nodes.contains(vertex[0].firstValue!) && Self.vertexRound(vertex) > 0
                && Self.children(vertex, es).allSatisfy { child in Self.vertexRound(child) == Self.vertexRound(vertex) - 1 }
        } && es.allSatisfy { edge in vs.contains(edge.first) && vs.contains(edge.second) }
            && correct.allSatisfy { node in round[node]! >= 0 }
    }

    @TLAName("Agreement") @Invariant var agreement: Bool {
        correct.allSatisfy { a in
            correct.allSatisfy { b in
                (0..<log[a]!.count).allSatisfy { index in index >= log[b]!.count || log[a]![index] == log[b]![index] }
            }
        }
    }

    @TLAName("Liveness") @Invariant var liveness: Bool {
        Self.rounds.allSatisfy { r in
            r < gst || schedule[(r - 1) % schedule.count] == Member.n1 || correct.allSatisfy { node in
                round[node]! < r + 2 || log[node]!.contains(Self.leaderVertex(r, schedule))
            }
        }
    }
}

package enum SailfishConsensusChecks {
    package typealias Run = SailfishConsensus.Machine.ValidationScenario

    package static var threeNodes: Run {
        get throws {
            try .run("ThreeNodes",
                     configuration: .init(schedule: [.n1, .n2, .n3]),
                     checking: [.TypeOK, .Agreement, .Liveness])
        }
    }

    package static var fourNodes: Run {
        get throws {
            try .run("FourNodes",
                     configuration: .init(schedule: [.n1, .n2, .n3, .n4]),
                     checking: [.TypeOK, .Agreement, .Liveness])
        }
    }

    package static var scenarios: [Run] { get throws { try [threeNodes, fourNodes] } }
}
