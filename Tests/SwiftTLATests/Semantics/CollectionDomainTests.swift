import SwiftTLACheckedModel
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler

@Suite("Array and set domains preserve choice and membership in struct models")
struct CollectionDomainTests {
    private typealias Model = CollectionDomainModel

    @Test("The Swift values include the empty collection, deduplicate members and preserve order within arrays")
    func swiftValues() {
        let sets: Set<Set<Int>> = [[], [1], [2], [1, 2]]
        let rows: Set<[Int]> = [[], [1, 1], [1, 2], [2, 1], [2, 2]]
        #expect(Set.all(subsetsOf: [1, 2, 1]) == sets)
        #expect(Array.all(of: [1, 2, 1], counts: [0, 2, 2]) == rows)
        #expect(Array.all(of: Set<Int>(), counts: 0...2) == [[]])
        let domain = Array.all(of: [1, 2])
        #expect(domain.contains(Array(repeating: 2, count: 10_000)))
        #expect(!domain.contains([2, 9]))
    }

    @Test("The generated action chooses once per distinct subset, even for an array with repeated elements")
    func choices() throws {
        let configuration = Model.Configuration(alphabet: [1, 2], lengths: [0, 2])
        let machines = try Model.Machine.initialMachines(configuration: configuration)
        let rows: Set<[Int]> = [[], [1, 1], [1, 2], [2, 1], [2, 2]]
        #expect(machines.count == rows.count)
        #expect(Set(machines.map { $0.state.row }) == rows)
        for machine in machines {
            let expected: Set<Set<Int>> = switch machine.state.row {
            case []: [[]]
            case [1, 1]: [[], [1]]
            case [2, 2]: [[], [2]]
            default: [[], [1], [2], [1, 2]]
            }
            let choices = try machine.successors().filter { $0.action == .choose }.map { $0.machine.state.chosen }
            #expect(choices.count == expected.count)
            #expect(Set(choices) == expected)
        }
    }

    @Test("A filtered powerset retains its nominal keys when assigned to a process slot", arguments: [false, true])
    func nominalPowersetChoice(filtered: Bool) throws {
        let filter = filtered ? ".filter { !$0.isEmpty }" : ""
        let source = #"""
        @TLAModel
        struct SlotTest {
            enum Key: CaseIterable, Sendable { case k1, k2 }
            enum Transaction: CaseIterable, Sendable { case t1, t2 }
            private static let keys = Set<Key>([.k1, .k2])
            private static let transactionIDs = Set<Transaction>([.t1, .t2])
            private(set) var readKeys: [Transaction: Set<Key>]
            private(set) var tx: Set<Transaction> = []
            init() {
                readKeys = Dictionary(uniqueKeysWithValues: Self.transactionIDs.map { ($0, Set<Key>()) })
            }
            private var transactions: Set<Transaction> { Self.transactionIDs }
            @TLAName("SlotTest") @Process
            private static func transaction(@In(\Self.transactions) id: Transaction) async throws {
                try await start(id)
            }
            @Step private mutating func start(_ id: Transaction) throws {
                let reads = try #oneOf(Set.all(subsetsOf: Self.keys)\#(filter))
                tx.insert(id)
                readKeys[id] = reads
            }
        }
        """#
        let model = try CompiledModel(source: source, declarationNamed: "SlotTest")
        #expect(try !model.nativeMembers().isEmpty)
        let checked = try checkedModel(source: source, declaration: "SlotTest")
        let reads = try #require(checked.fields.first { $0.name.swift == "readKeys" })
        guard case .dictionary(_, .set(let keyType)) = reads.type,
              case .enumeration(let key) = keyType else {
            Issue.record("Expected the nominal key type in each transaction's read set")
            return
        }
        #expect(key.name == "Key")
        #expect(key.cases.map(\.name) == ["k1", "k2"])
        let start = try #require(checked.actions.first { $0.name.swift == "start" })
        let choices = start.body.compactMap { statement -> (LocalID, SwiftTLACheckedModel.Expr)? in
            guard case .pick(let local, let domain, _) = statement else { return nil }
            return (local, domain)
        }
        try #require(choices.count == 1)
        let (local, domain) = try #require(choices.first)
        #expect(domain.type == .set(.set(keyType)))
        #expect(checked.locals[local.index].type == .set(keyType))
        let powerSet: SwiftTLACheckedModel.Expr
        if filtered {
            guard case .quantified(.filter, _, let over, _) = domain.kind else {
                Issue.record("Expected the filter over the nominal powerset")
                return
            }
            powerSet = over
        } else {
            powerSet = domain
        }
        #expect(powerSet.type == .set(.set(keyType)))
        if case .apply(.powerSet, let operands) = powerSet.kind {
            #expect(operands.map(\.type) == [.set(keyType)])
        } else {
            Issue.record("Expected the checked powerset operation")
        }
    }

    @Test("Empty and invalid length domains retain their distinct meanings")
    func lengthDomains() throws {
        let empty = try Model.Machine.initialMachines(configuration: .init(alphabet: [], lengths: [0, 1]))
        #expect(empty.map { $0.state.row } == [[]])
        #expect(try Model.Machine.initialMachines(configuration: .init(alphabet: [1], lengths: [])).isEmpty)
        do {
            _ = try Model.Machine.initialMachines(configuration: .init(alphabet: [1], lengths: [-1, 0]))
            Issue.record("Startup accepted a negative sequence length")
        } catch let event as InitialEvaluationFailure {
            #expect(event.site == .initializer(0))
            #expect(event.failure == .noMatchingCase)
            let prefix = try event.formalBindingsBeforeFailure()
            #expect(prefix.entries.isEmpty)
        }
    }

    @Test("Unbounded sequence membership checks each reached row without trying to enumerate Seq")
    func membership() throws {
        let scenario = CheckRequest<Model.Machine>("membership",
            configuration: .init(alphabet: [1, 2], lengths: [0, 2]), checking: [.Members])
        let graph = try scenario.explore(maximumStates: 100)
        #expect(graph.safetyViolations.count == 5)
        for (snapshot, failures) in graph.safetyViolations {
            #expect(snapshot.state.row == [9])
            #expect(failures == [.invariant(.Members)])
        }
        let tla = try checkedScenario(scenario, in: "CollectionDomainFixtures.swift").tlaBundle.tla
        #expect(tla.contains("Seq(alphabet)"))
        #expect(tla.contains("SUBSET"))
    }
}
