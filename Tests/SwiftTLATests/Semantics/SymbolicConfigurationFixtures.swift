import SwiftTLA
import SwiftTLAMacros

/// `limit` ranges over a large `@In` range and `input` must be a sequence of the configured `members`
/// (`Seq(members)`), so the configuration checks membership without enumerating either domain.
@TLAName("SymbolicConfiguration") @TLAModel
struct SymbolicConfigurationModel {
    @In(Set<Set<Int>>([Set<Int>([]), Set<Int>([1, 2])])) let members: Set<Int>
    let input: [Int]
    @In(0...1_000_000_000) let limit: Int

    private(set) var sequence: [Int]

    init(members: Set<Int>, input: [Int], limit: Int) {
        self.members = members
        self.input = input
        self.limit = limit
        sequence = input
    }

    @TLAName("symbolicConfiguration") @Process
    private static func run() async throws {
        try await append()
    }

    @Step private mutating func append() throws {
        try #when(sequence.count < limit && members.contains(1))
        sequence.append(1)
    }

    @TLAName("InputElements") @Assumption var inputElements: Bool { Array.all(of: members).contains(input) }

    @TLAName("Elements") @Invariant var elements: Bool { Array.all(of: members).contains(sequence) }
}

extension SymbolicConfigurationModel {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [.init("example", label: "Example", configuration: try .init(members: [1, 2], input: [1, 2], limit: 1_000_000_000),
              checking: Set(Machine.Property.allCases))]
    }
}
