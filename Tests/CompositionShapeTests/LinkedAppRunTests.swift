@testable import SwiftTLA
import Testing

/// A holder of linked members runs in an app as the check composes it: `LinkedApp` wires its actors from the
/// generated links alone, and every run, heard by an observer, is a path of the composer's graph, step by step, each
/// step by the same model, its mailboxes holding the same messages after it, and its models' values the composer's at
/// the end. The test plays the app: each round it sends the top model one input the composer can take where the run
/// stands, and waits until the system is quiet.
@Suite("Linked holders run in an app within the check", .timeLimit(.minutes(5)))
struct LinkedAppRunTests {
    static let shapes: [AppShape] = [
        .init(T_L1_NNN._SwiftTLASystem.self, "T_L1_NNN"),
        .init(T_L1_NNS._SwiftTLASystem.self, "T_L1_NNS"),
        .init(T_L1_NLN._SwiftTLASystem.self, "T_L1_NLN"),
        .init(T_L1_NLS._SwiftTLASystem.self, "T_L1_NLS"),
        .init(T_L1_PNN._SwiftTLASystem.self, "T_L1_PNN"),
        .init(T_L1_PNS._SwiftTLASystem.self, "T_L1_PNS"),
        .init(T_L1_PLN._SwiftTLASystem.self, "T_L1_PLN"),
        .init(T_L1_PLS._SwiftTLASystem.self, "T_L1_PLS"),
        .init(T_L1_PNA._SwiftTLASystem.self, "T_L1_PNA"),
        .init(T_L1_PLA._SwiftTLASystem.self, "T_L1_PLA"),
    ]

    static let runs = 100
    static let rounds = 6

    @Test("Every observed app run is a path of the composer's graph", arguments: shapes)
    func appRunIsAPathOfTheCheck(_ shape: AppShape) async throws {
        try await shape.check(Self.runs, Self.rounds)
    }
}
