@testable import SwiftTLA
import SwiftTLAMacros
import Testing

@TLAModel
struct ReductionScalar {
    private(set) var count = 0

    @Action mutating func advance() {
        count += 1
    }
}

@TLAModel
struct ReductionConfiguredLeaf {
    let amount: Int
    let permitsAdvance: Bool
    private(set) var count = 0
    private(set) var advanced = false

    @Action mutating func advance() -> Int {
        if permitsAdvance {
            count += amount
            advanced = true
        }
        return count
    }
}

struct ReductionStateTests {
    @Test func scalarProjectsANoninitialSnapshot() throws {
        typealias Machine = ReductionScalar
        let start = try Machine.makeMachine()
        let projectedConfiguration = try start._reductionConfiguration()
        let configuration = try #require(projectedConfiguration)
        #expect(configuration.entries.isEmpty)

        var reached = start
        try reached.step(.advance)
        try reached.step(.advance)
        let projection = try reached.formalProjection(of: reached.snapshot)
        let token = try #require(TLAStateProjection.Token(validating: "count"))
        #expect(projection.value(for: token) == .int(2))
        #expect(reached.count == 2)
        #expect(try reached._reductionConfiguration() == configuration)
        #expect(start.count == 0)
        try expectDigest(Machine._compiledSwiftDigest)
    }

    @Test func configuredLeafRetainsItsOwnConfiguration() throws {
        typealias Machine = ReductionConfiguredLeaf
        let start = try Machine.makeMachine(configuration: .init(amount: 3, permitsAdvance: true))
        let differentAmount = try Machine.makeMachine(configuration: .init(amount: 5, permitsAdvance: true))
        let differentPermission = try Machine.makeMachine(configuration: .init(amount: 3, permitsAdvance: false))
        let projectedConfiguration = try start._reductionConfiguration()
        let configuration = try #require(projectedConfiguration)
        let amount = try #require(TLAStateProjection.Token(validating: "amount"))
        let permission = try #require(TLAStateProjection.Token(validating: "permitsAdvance"))
        #expect(configuration.value(for: amount) == .int(3))
        #expect(configuration.value(for: permission) == .bool(true))
        #expect(configuration.entries.count == 2)
        let projectedOtherAmount = try differentAmount._reductionConfiguration()
        let projectedOtherPermission = try differentPermission._reductionConfiguration()
        let otherAmount = try #require(projectedOtherAmount)
        let otherPermission = try #require(projectedOtherPermission)
        #expect(configuration != otherAmount)
        #expect(configuration != otherPermission)
        #expect(otherAmount != otherPermission)

        let steps = try start.inputBindings(for: .advance)
        let outcome = try #require(steps.first)
        let reply = try #require(outcome.requests.first)
        let result = try reply.value(as: Int.self)
        #expect(result == 3)
        let projection = try outcome.member.formalProjection(of: outcome.member.snapshot)
        let count = try #require(TLAStateProjection.Token(validating: "count"))
        let advanced = try #require(TLAStateProjection.Token(validating: "advanced"))
        #expect(projection.value(for: count) == .int(3))
        #expect(projection.value(for: advanced) == .bool(true))
        #expect(outcome.member.configuration == start.configuration)
        #expect(try outcome.member._reductionConfiguration() == configuration)
        let nextSteps = try outcome.member.inputBindings(for: .advance)
        let next = try #require(nextSteps.first)
        #expect(next.member.count == 6)
        let nextReply = try #require(next.requests.first)
        let nextResult = try nextReply.value(as: Int.self)
        #expect(nextResult == 6)
        #expect(start.count == 0)
        #expect(!start.advanced)
        try expectDigest(Machine._compiledSwiftDigest)
    }

    @Test func configurationProjectionRetainsFalseAndZero() throws {
        typealias Machine = ReductionConfiguredLeaf
        let machine = try Machine.makeMachine(configuration: .init(amount: 0, permitsAdvance: false))
        let projectedConfiguration = try machine._reductionConfiguration()
        let configuration = try #require(projectedConfiguration)
        let amount = try #require(TLAStateProjection.Token(validating: "amount"))
        let permission = try #require(TLAStateProjection.Token(validating: "permitsAdvance"))
        #expect(configuration.value(for: amount) == .int(0))
        #expect(configuration.value(for: permission) == .bool(false))
        let steps = try machine.inputBindings(for: .advance)
        let unchanged = try #require(steps.first)
        #expect(unchanged.member.snapshot == machine.snapshot)
        #expect(try unchanged.member._reductionConfiguration() == configuration)
    }

    @Test func rejectsInvalidRestoredFieldSetsAndTypes() throws {
        typealias Machine = ReductionConfiguredLeaf
        let start = try Machine.makeMachine(configuration: .init(amount: 3, permitsAdvance: false))
        let node = LinkedNode(path: "leaf", index: 0, starts: [SystemMemberState(start)], route: nil,
                              copies: false, bounds: [:], selection: [], children: [], reason: nil) { _, _, _ in
            .init(refused: [], failed: [], reached: [], idle: true)
        }
        let children = try LinkedSearch()
        var keys: [SystemMemberState] = []
        let graph = try discoverMember(start, node: node, children: children, limit: 1, keys: &keys)
        let relation = try graph.partition(budget: 10)
        let rebound: (TLAStateProjection) throws -> [SystemMemberState] = { projection in
            let archive = try LinkedArchive(keys: [projection], graph: graph, relation: relation)
            return try archive.rebind(start, node: node, children: children).ordered
        }
        let projection = try start.formalProjection(of: start.snapshot)
        #expect(try rebound(projection) == keys)
        let settings = try #require(try start._reductionConfiguration())
        #expect(throws: LinkedPlanError.self) { _ = try rebound(settings) }
        let count = try #require(TLAStateProjection.Token(validating: "count"))
        let advanced = try #require(TLAStateProjection.Token(validating: "advanced"))
        let extra = try #require(TLAStateProjection.Token(validating: "extra"))
        let validCount = TLAStateProjection.Entry(token: count, value: .int(0))
        let validAdvanced = TLAStateProjection.Entry(token: advanced, value: .bool(false))
        let invalid: [[TLAStateProjection.Entry]] = [
            [validCount],
            [validAdvanced],
            [validCount, validAdvanced, .init(token: extra, value: .bool(false))],
            [.init(token: count, value: .bool(true)), validAdvanced],
            [validCount, .init(token: advanced, value: .int(1))],
        ]
        for entries in invalid {
            let projection = try TLAStateProjection(validating: entries)
            #expect(throws: LinkedPlanError.self) { _ = try rebound(projection) }
        }
    }

    private func expectDigest(_ digest: String?) throws {
        let digest = try #require(digest)
        #expect(digest.utf8.count == 64)
        #expect(digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) || (65...70).contains($0) })
    }
}
