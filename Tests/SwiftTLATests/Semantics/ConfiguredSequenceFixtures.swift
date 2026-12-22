import SwiftTLA
import SwiftTLAMacros

/// A process step names its configured sequence domain through local aliases; the choice still reads the configured
/// limit. The process gives the model hidden control state (`pc`) beside `row`.
@TLAModel
struct ConfiguredAlgorithmBindingMachine {
    let limit: Int

    private(set) var row: [Int] = []

    @Process
    private static func run() async throws {
        try await adopt()
    }

    @Step private mutating func adopt() throws {
        let lengths = 1...limit
        let domain = Array.all(of: Set([7]), counts: lengths)
        let rows = domain
        let chosen = try #oneOf(rows)
        row = chosen
    }

    @TLAName("Bounded") @Invariant var bounded: Bool { row.count <= limit }
}

extension ConfiguredAlgorithmBindingMachine {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [
            .init("one", label: "One", configuration: .init(limit: 1), checking: [.Bounded]),
            .init("two", label: "Two", configuration: .init(limit: 2), checking: [.Bounded])
        ]
    }
}

/// Starting sequences drawn from configured members and lengths, as plain rows and as nondecreasing rows.
@TLAModel
struct ConfiguredSequenceDomainMachine {
    package let members: Set<Int>
    package let lengths: Set<Int>

    private(set) var row: [Int]
    private(set) var sorted: [Int]

    init(members: Set<Int>, lengths: Set<Int>) {
        self.members = members
        self.lengths = lengths
        row = #anyOf(Array.all(of: members, counts: lengths))
        sorted = #anyOf(Array.allSorted(of: members, counts: lengths))
    }

    @Action mutating func stay() throws { try #when(true) }
    @TLAName("Bounded") @Invariant var bounded: Bool { row.count <= 2 && sorted.count <= 2 }
}

extension ConfiguredSequenceDomainMachine {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [
            .init("empty", label: "Empty", configuration: .init(members: [], lengths: [0, 1, 2]), checking: [.Bounded]),
            .init("one", label: "One", configuration: .init(members: [1], lengths: [0, 1, 2]), checking: [.Bounded]),
            .init("two", label: "Two", configuration: .init(members: [1, 2], lengths: [0, 1, 2]), checking: [.Bounded]),
            .init("zeroLength", label: "Zero length", configuration: .init(members: [1, 2], lengths: [0]),
                 checking: [.Bounded]),
            .init("positiveLengths", label: "Positive lengths", configuration: .init(members: [1, 2], lengths: [1, 2]),
                 checking: [.Bounded])
        ]
    }
}

@TLAModel
struct NominalSequenceMachine {
    enum Choice: CaseIterable {
        case one, two
    }

    package let members: FormalSet<Choice>
    package let limit: Int

    private(set) var row: [Choice]

    init(members: FormalSet<Choice>, limit: Int) {
        self.members = members
        self.limit = limit
        row = #anyOf(Array.all(of: members, counts: 0...limit))
    }

    @Action mutating func stay() throws { try #when(true) }
    @TLAName("Bounded") @Invariant var bounded: Bool { row.count <= limit }
}
