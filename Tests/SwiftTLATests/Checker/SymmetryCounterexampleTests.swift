import CompilerFixtures
import Testing
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
private enum IdentitySensitiveSymmetryModel {

    enum Member: String, FiniteTLAValueDomain {
        case a, b
        static var defaultValue: Self { .a }
        static let finiteValues: [Self] = [.a, .b]
    }

    @_FixtureState struct State {
        var member: Member
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                member: .value(Member.a))
            Symmetry("members", Set(Member.all))
            Algorithm("algorithm") {
                Do(Action.advance) { Assign(state.member, to: Member.b) }
                Invariant("staysA") { state.member == Member.a }
            }
        }
    }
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
