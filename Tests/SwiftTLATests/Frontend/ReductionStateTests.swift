import SwiftTLA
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
    @Test func scalarRestoresANoninitialSnapshot() throws {
        typealias Machine = ReductionScalar.Machine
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
        let restoredMachine = try start._restoringReductionState(projection)
        let restored = try #require(restoredMachine)
        #expect(restored.snapshot == reached.snapshot)
        #expect(restored.state.count == 2)
        let restoredConfiguration = try restored._reductionConfiguration()
        #expect(restoredConfiguration == configuration)
        #expect(start.state.count == 0)
        try expectDigest(Machine._compiledSwiftDigest)
    }

    @Test func configuredLeafRestoresStateWithItsOwnConfiguration() throws {
        typealias Machine = ReductionConfiguredLeaf.Machine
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
        let restoredMachine = try start._restoringReductionState(projection)
        let restored = try #require(restoredMachine)
        #expect(restored.snapshot == outcome.member.snapshot)
        #expect(restored.configuration == start.configuration)
        #expect(restored.state.count == 3)
        #expect(restored.state.advanced)
        let restoredConfiguration = try restored._reductionConfiguration()
        #expect(restoredConfiguration == configuration)
        #expect(start.state.count == 0)
        #expect(!start.state.advanced)

        // The restored machine retains its configuration for future action execution.
        let nextSteps = try restored.inputBindings(for: .advance)
        let next = try #require(nextSteps.first)
        #expect(next.member.state.count == 6)
        let nextReply = try #require(next.requests.first)
        let nextResult = try nextReply.value(as: Int.self)
        #expect(nextResult == 6)

        // Decode false and zero into a machine currently holding true and a nonzero value.
        let original = try start.formalProjection(of: start.snapshot)
        let resetMachine = try next.member._restoringReductionState(original)
        let reset = try #require(resetMachine)
        #expect(reset.snapshot == start.snapshot)
        #expect(reset.state.count == 0)
        #expect(!reset.state.advanced)
        #expect(reset.configuration == start.configuration)
        try expectDigest(Machine._compiledSwiftDigest)
    }

    @Test func configurationProjectionRetainsFalseAndZero() throws {
        typealias Machine = ReductionConfiguredLeaf.Machine
        let machine = try Machine.makeMachine(configuration: .init(amount: 0, permitsAdvance: false))
        let projectedConfiguration = try machine._reductionConfiguration()
        let configuration = try #require(projectedConfiguration)
        let amount = try #require(TLAStateProjection.Token(validating: "amount"))
        let permission = try #require(TLAStateProjection.Token(validating: "permitsAdvance"))
        #expect(configuration.value(for: amount) == .int(0))
        #expect(configuration.value(for: permission) == .bool(false))
        let projection = try machine.formalProjection(of: machine.snapshot)
        let restoredMachine = try machine._restoringReductionState(projection)
        let restored = try #require(restoredMachine)
        let restoredConfiguration = try restored._reductionConfiguration()
        #expect(restoredConfiguration == configuration)
        let wrongFields = try? machine._restoringReductionState(configuration)
        #expect(wrongFields == nil)
    }

    @Test func rejectsInvalidRestoredFieldSetsAndTypes() throws {
        typealias Machine = ReductionConfiguredLeaf.Machine
        let start = try Machine.makeMachine(configuration: .init(amount: 3, permitsAdvance: true))
        let count = try #require(TLAStateProjection.Token(validating: "count"))
        let advanced = try #require(TLAStateProjection.Token(validating: "advanced"))
        let extra = try #require(TLAStateProjection.Token(validating: "extra"))
        let validCount = TLAStateProjection.Entry(token: count, value: .int(3))
        let validAdvanced = TLAStateProjection.Entry(token: advanced, value: .bool(true))
        let invalid: [[TLAStateProjection.Entry]] = [
            [validCount],
            [validAdvanced],
            [validCount, validAdvanced, .init(token: extra, value: .bool(false))],
            [.init(token: count, value: .bool(true)), validAdvanced],
            [validCount, .init(token: advanced, value: .int(1))],
        ]
        for entries in invalid {
            let projection = try TLAStateProjection(validating: entries)
            let restored = try? start._restoringReductionState(projection)
            #expect(restored == nil)
        }
    }

    private func expectDigest(_ digest: String?) throws {
        let digest = try #require(digest)
        #expect(digest.utf8.count == 64)
        #expect(digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) || (65...70).contains($0) })
    }
}
