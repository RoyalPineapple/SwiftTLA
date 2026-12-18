import Testing
import SwiftTLA
import SwiftTLAMacros

/// The symmetry permutes `a` and `b`, but the invariant tells them apart, so reducing by it would hide the failure.
@TLAModel
struct IdentitySensitiveSymmetryModel {
    enum Member: String, CaseIterable, FiniteTLAValueDomain {
        case a, b
        static var defaultValue: Self { .a }
        static let finiteValues: [Self] = [.a, .b]
    }

    private(set) var member: Member = .a

    @TLAName("members") @Symmetry var memberSymmetry: Set<Member> { Set(Member.allCases) }

    @TLAName("algorithm") @Process
    private static func run() async throws {
        try await advance()
    }

    @Step private mutating func advance() {
        member = .b
    }

    @Invariant var staysA: Bool { member == .a }
}

@Suite("symmetry must not hide counterexamples")
struct SymmetryCounterexampleTests {
    @Test("native checking retains identity-dependent states and the invariant counterexample")
    func retainsIdentityDependentViolation() throws {
        let graph = try ReachabilityGraph(
            initialMachines: IdentitySensitiveSymmetryModel.Machine.initialMachines(), maximumStates: 4,
            checking: .init(properties: [.staysA], checkDeadlock: false)
        )
        #expect(Set(graph.initialStates.map { $0.state.member }) == [.a])
        #expect(Set(graph.transitions.keys.map { $0.state.member }) == [.a, .b])
        let failure = try #require(graph.safetyViolations.first { $0.key.state.member == .b })
        #expect(failure.value == [.invariant(.staysA)])
        let trace = try graph.trace(to: failure.key)
        #expect(trace.map { $0.state.state.member } == [.a, .b])
        #expect(trace.last?.action == .advance)
    }
}
