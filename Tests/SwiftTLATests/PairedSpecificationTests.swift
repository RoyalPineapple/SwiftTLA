import Foundation
import Testing
@testable import SwiftTLA
import SwiftTLANativeCompiler

/// A pair written in user code: what `#spec(running:_:)` builds at run time, and what the compiler reports.
struct PairedSpecificationTests {
    private typealias Fixture = PairedModelSourceFixture

    /// The compiler's diagnostic for a pair's source text, or nil when the pair compiles.
    private func failure(members: [String] = [Fixture.asker, Fixture.helper], body: String) -> String? {
        do {
            _ = try CompiledModel(source: Fixture.pairSource(members: members, body: body), declarationNamed: "AskAndServe")
            return nil
        } catch {
            return String(describing: error)
        }
    }

    @Test("the pair built at run time is the combined model the compiler reads from the same source")
    func runtimeSpecificationMatchesTheSource() throws {
        let read = try syntaxSource(LendingDesk.self, in: "PairedMachineCheckingFixtures.swift")
        let built = LendingDesk.spec

        #expect(built.diagnostics.isEmpty)
        #expect(built.name == "LendingDesk")
        #expect(built.variables.map(\.name) == read.variables.map(\.name))
        #expect(built.sourceAtomicSteps.map(\.model.statements) == read.sourceAtomicSteps.map(\.model.statements))
        #expect(built.invariants.map(\.name) == read.invariants.map(\.name))
        #expect(built.invariants.map(\.body) == read.invariants.map(\.body))
        #expect(built.reachabilityProperties.map(\.body) == read.reachabilityProperties.map(\.body))
        #expect(built.temporalProperties.map(\.expr) == read.temporalProperties.map(\.expr))
        #expect(built.fairness == read.fairness)
        // Two wires, one of them discarding: three delivery steps after the six steps of the two models.
        #expect(built.sourceAtomicSteps.map(\.model.label.name) == [
            "desk_open", "desk_close", "desk_requested", "borrower_request", "borrower_received", "borrower_giveBack",
            "deliver_desk_recall", "discard_desk_recall", "deliver_borrower_request"
        ])
    }

    @Test("a wire that names an effect no step issues is reported with the effects that are issued")
    func unknownEffect() {
        let message = failure(body: "Deliver(asker.effects.shout, to: helper, as: .serve)")

        #expect(message?.contains("no step issues 'shout'; issued effects: [\"log()\", \"request()\"]") == true)
    }

    @Test("a wire that names an action the receiver does not have is reported with the receiver's actions")
    func unknownAction() {
        #expect(failure(body: "Deliver(asker.effects.request, to: helper, as: .sleep)")?
            .contains("'sleep' is not an action of 'Helper'. Its actions: serve.") == true)
    }

    @Test("a wire whose effect and action take different arguments is reported")
    func mismatchedPayload() {
        let message = failure(members: [Fixture.counter, Fixture.helper],
            body: "Deliver(asker.effects.note, to: helper, as: .serve)")

        #expect(message?.contains("the payload of 'helper.serve': ()") == true)
        #expect(message?.contains("the arguments of 'note(count:)': (Int)") == true)
    }

    @Test("a model the pair runs must be declared inside the pair")
    func modelNotNested() {
        #expect(failure(members: [Fixture.asker], body: Fixture.wires)?
            .contains("Declare the model 'Helper' inside 'AskAndServe'.") == true)
    }

    @Test("a wired action whose body can wait after its guard is reported")
    func wiredActionThatWaits() {
        let waiting = Fixture.helper.replacingOccurrences(of: "effects.reply()", with: "Guard(state.served < 5)\n effects.reply()")

        #expect(failure(members: [Fixture.asker, waiting], body: Fixture.wires)?
            .contains("a wired action whose whole condition is its `when:` guard") == true)
    }

    @Test("a state field of a type the pair cannot combine is reported")
    func unsupportedStateField() {
        let listed = Fixture.helper.replacingOccurrences(of: "var served: Int = 0", with: "var served: Int = 0\n var seen: [Int] = []")

        #expect(failure(members: [Fixture.asker, listed], body: Fixture.wires)?
            .contains("State field 'seen' of 'Helper' has a type that a pair does not combine yet.") == true)
    }
}
