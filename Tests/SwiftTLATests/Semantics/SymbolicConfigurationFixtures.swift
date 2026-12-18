import SwiftTLA
import SwiftTLAMacros

/// `input` ranges over the sequences of the configured `members`, so the configuration checks membership in
/// `Seq(members)` without enumerating it.
@TLAModel(named: "SymbolicConfiguration")
struct SymbolicConfigurationModel {
    @TLADomain(Set<Set<Int>>([Set<Int>([]), Set<Int>([1, 2])])) let members: Set<Int>
    @TLADomain(from: \Self.members, { members in Sequences(of: members) }) let input: [Int]
    @TLADomain(IntRange(0, through: 1_000_000_000)) let limit: Int

    private(set) var sequence: [Int]

    init(members: Set<Int>, input: [Int], limit: Int) {
        self.members = members
        self.input = input
        self.limit = limit
        sequence = input
    }

    @Process("symbolicConfiguration", label: "SymbolicConfiguration")
    private static func run() async throws {
        try await append()
    }

    private mutating func append() throws {
        try require(sequence.count < limit && members.contains(1))
        sequence.append(1)
    }

    @TLAName("Elements") @Invariant var elements: Bool { Array.all(of: members).contains(sequence) }

    static func scenarios() throws -> [Machine.ValidationScenario] {
        [.run("example", label: "Example", configuration: try .init(members: [1, 2], input: [1, 2], limit: 1_000_000_000),
              checking: Set(Machine.Property.allCases))]
    }
}
