import Foundation
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLANativeCompiler

/// The syntax front end reads a pair's declaration into the input of the combining pass.
/// Every expected value here was derived by reading, not by a run: UNCONFIRMED.
struct PairedModelSourceTests {
    private typealias Fixture = PairedModelSourceFixture

    private func message(_ declaration: EnumDeclSyntax) -> String? {
        do {
            _ = try PairedModelSource.machines(in: declaration)
            return nil
        } catch let diagnostic as SourceParseDiagnostic {
            return diagnostic.message
        } catch {
            return "unexpected error: \(error)"
        }
    }

    @Test("the two nested models and the wires of a pair are read from its declaration")
    func readsPair() throws {
        let pair = try #require(try PairedModelSource.machines(in: Fixture.pair()))

        // UNCONFIRMED
        #expect(pair.name == "AskAndServe")
        #expect(pair.first.role == "asker")
        #expect(pair.second.role == "helper")
        #expect(pair.capacity == 2)
        #expect(pair.wires == [
            .init(from: .first, effect: "request", action: "serve"),
            .init(from: .second, effect: "reply", action: "answered", unaccepted: .discard)
        ])
        #expect(pair.first.model.variables.map(\.name) == ["pending", "answers"])
        #expect(pair.first.model.sourceAtomicSteps.map(\.model.label.name) == ["ask", "answered"])
        #expect(pair.second.model.sourceAtomicSteps.map(\.model.label.name) == ["serve"])
    }

    @Test("the pair read from source combines into one model")
    func combinesPair() throws {
        let combined = try #require(try PairedModelSource.machines(in: Fixture.pair())).combined()

        // UNCONFIRMED
        #expect(combined.variables.map(\.name) == [
            "askerPending", "askerAnswers", "helperServed", "$swiftTLA.queue.asker", "$swiftTLA.queue.helper"
        ])
        #expect(combined.sourceAtomicSteps.map(\.model.label.name) == [
            "asker_ask", "asker_answered", "helper_serve",
            "deliver_asker_request", "deliver_helper_reply", "discard_helper_reply"
        ])
        #expect(combined.fairness == [
            .weakFairness("deliver_asker_request"),
            .weakFairnessActionGroup(["deliver_helper_reply", "discard_helper_reply"])
        ])
    }

    @Test("the queue size can be written, and an ordinary specification is not a pair")
    func capacityAndOrdinaryModel() throws {
        let sized = try #require(try PairedModelSource.machines(
            in: Fixture.pair(header: "running: Asker.self, Helper.self, capacity: 1")))
        let ordinary = try #require(try Fixture.pair().memberBlock.members.first?.decl.as(EnumDeclSyntax.self))

        // UNCONFIRMED
        #expect(sized.capacity == 1)
        #expect(try PairedModelSource.machines(in: ordinary) == nil)
        #expect(message(try Fixture.pair(header: "running: Asker.self, Helper.self, capacity: 0"))
            == "Give the queue size as a positive integer literal: capacity: 2.")
    }

    @Test("a model named by the pair must be nested in the pair's declaration")
    func modelNotNested() throws {
        // UNCONFIRMED
        #expect(message(try Fixture.pair(members: [Fixture.asker]))
            == "Declare the model 'Helper' inside 'AskAndServe'. The pair reads the two models from its own declaration.")
        #expect(message(try Fixture.pair(members: [Fixture.asker, Fixture.helper.replacingOccurrences(of: "@TLAModel\n", with: "")]))
            == "Mark 'Helper' with @TLAModel: a pair runs two models.")
    }

    @Test("a wire must name an action case of the receiver")
    func unknownAction() throws {
        // UNCONFIRMED
        #expect(message(try Fixture.pair(body: "Deliver(asker.effects.request, to: helper, as: .sleep)"))
            == "'sleep' is not an action of 'Helper'. Its actions: serve.")
    }

    @Test("a wire must name an effect that the sender issues")
    func unknownEffect() throws {
        let pair = try #require(try PairedModelSource.machines(
            in: Fixture.pair(body: "Deliver(asker.effects.shout, to: helper, as: .serve)")))

        // UNCONFIRMED. The pass reports it: the effect's declaration is outside what the macro reads.
        #expect(throws: CompilationDiagnostic.self) { try pair.combined() }
    }

    @Test("a wire goes from one machine of the pair to the other")
    func wireShape() throws {
        // UNCONFIRMED
        #expect(message(try Fixture.pair(body: "Deliver(asker.effects.request, to: asker, as: .answered)"))
            == "Deliver an effect of 'asker' to the other machine.")
        #expect(message(try Fixture.pair(body: "Deliver(link.effects.request, to: helper, as: .serve)"))
            == "Name the effect through its machine: asker.effects.name or helper.effects.name.")
        #expect(message(try Fixture.pair(body: "Deliver(asker.effects.request, to: helper, as: .serve, unaccepted: .ignore)"))
            == "Write unaccepted: .discard, or leave the argument out to report the message.")
        #expect(message(try Fixture.pair(parameters: "asker, helper"))
            == "Name the two machines and the link: { first, second, link in … }.")
    }
}
