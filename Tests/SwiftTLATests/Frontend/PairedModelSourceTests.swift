import Foundation
import SharedTypeFixtures
import SwiftSyntax
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

/// The syntax front end reads a pair's declaration into the input of the combining pass.
struct PairedModelSourceTests {
    private typealias Fixture = PairedModelSourceFixture

    private func message(_ declaration: StructDeclSyntax) -> String? {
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

    @Test("qualified pair types supply the same wires, actions and formal model")
    func readsQualifiedPairMethod() throws {
        let body = Fixture.wires + "\n" + """
            let waiting = asker.state.pending == 1
            Always("QuietMeansServed") { !link.isQuiet || !waiting || helper.state.served > 0 }
            """
        let baseline = Fixture.pairSource(body: body)
        let source = baseline.replacingOccurrences(of: "@PairBuilder", with: "@SwiftTLA.PairBuilder")
            .replacingOccurrences(of: "asker: MachineInPair", with: "asker: SwiftTLA.MachineInPair")
        let unqualified = try CompiledModel(source: baseline, declarationNamed: "AskAndServe").render()
        let compiled = try CompiledModel(source: source, declarationNamed: "AskAndServe").render()
        #expect(compiled.actions == unqualified.actions)
        #expect(compiled.tlaBundle.root.tla == unqualified.tlaBundle.root.tla)

        let malformed = source.replacingOccurrences(of: "link: PairLink", with: "link: Bool")
        do {
            _ = try CompiledModel(source: malformed, declarationNamed: "AskAndServe")
            Issue.record("The pair method accepted a Bool in place of its link.")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.message.hasPrefix("Write @PairBuilder static func pair("))
        }
    }

    @Test("the pair read from source combines into one model")
    func combinesPair() throws {
        let combined = try #require(try PairedModelSource.machines(in: Fixture.pair())).combined()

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
            in: Fixture.pair(capacity: "1")))
        let ordinary = try #require(try Fixture.pair().memberBlock.members.first?.decl.as(StructDeclSyntax.self))

        #expect(sized.capacity == 1)
        #expect(try PairedModelSource.machines(in: ordinary) == nil)
        #expect(message(try Fixture.pair(capacity: "0"))
            == "Give the queue size as a positive integer literal: static let queueCapacity = 2.")
    }

    @Test("a model named by the pair must be nested in the pair's declaration")
    func modelNotNested() throws {
        #expect(message(try Fixture.pair(members: [Fixture.asker]))
            == "Declare the model 'Helper' inside 'AskAndServe'. The pair reads the two models from its own declaration.")
        #expect(message(try Fixture.pair(members: [Fixture.asker, Fixture.helper.replacingOccurrences(of: "@TLAModel(effects: HelperEffects.self)\n", with: "")]))
            == "Mark 'Helper' with @TLAModel: a pair runs two models.")
    }

    @Test("a pair runs models that name a client's own model macro")
    func readsClientModels() throws {
        let models = [Fixture.asker, Fixture.helper].map { $0.replacingOccurrences(of: "@TLAModel(", with: "@TicketModel(") }
        let pair = try #require(try PairedModelSource.machines(in: Fixture.pair(members: models)))
        #expect(pair.first.role == "asker")
        #expect(pair.second.role == "helper")
        #expect(try pair.combined().sourceAtomicSteps.contains { $0.model.label.name == "deliver_asker_request" })
    }

    @Test("pair requests bind both effect families outside the generated receiver alias")
    func keepsReceiverAliasOutOfParticipantLookup() throws {
        let members = try compiledFixture(QueuePriorityPair.self, in: "PairedMachineCheckingFixtures.swift").nativeMembers()
        let aliases = members.compactMap { $0.as(TypeAliasDeclSyntax.self) }.map(\.trimmedDescription)
        #expect(aliases.contains("public typealias _PairFirstEffectFamily = Sender.State.Effects"))
        #expect(aliases.contains("public typealias _PairSecondEffectFamily = Receiver.State.Effects"))

        let requests = try #require(members.compactMap { $0.as(StructDeclSyntax.self) }
            .first { $0.name.text == "Requests" })
        let receiver = try #require(requests.memberBlock.members.compactMap { $0.decl.as(TypeAliasDeclSyntax.self) }
            .first { $0.name.text == "Receiver" })
        #expect(receiver.initializer.value.trimmedDescription
            == "(sender: _PairFirstEffectFamily.Receiver, receiver: _PairSecondEffectFamily.Receiver)")
        for family in ["_PairFirstEffectFamily", "_PairSecondEffectFamily"] {
            #expect(requests.description.contains("\(family).describe(own)"))
            #expect(requests.description.contains("\(family).prepare(own)"))
        }
    }

    @Test("a wire must name an action case of the receiver")
    func unknownAction() throws {
        #expect(message(try Fixture.pair(body: "Deliver(asker.effects.request, to: helper, as: .sleep)"))
            == "'sleep' is not an action of 'Helper'. Its actions: serve.")
    }

    @Test("a wire must name an effect that the sender issues")
    func unknownEffect() throws {
        let pair = try #require(try PairedModelSource.machines(
            in: Fixture.pair(body: "Deliver(asker.effects.shout, to: helper, as: .serve)")))

        // The pass reports it: the effect's declaration is outside what the macro reads.
        #expect(throws: CompilationDiagnostic.self) { try pair.combined() }
    }

    @Test("a wire goes from one machine of the pair to the other")
    func wireShape() throws {
        #expect(message(try Fixture.pair(body: "Deliver(asker.effects.request, to: asker, as: .answered)"))
            == "Deliver an effect of 'asker' to the other machine.")
        #expect(message(try Fixture.pair(body: "Deliver(link.effects.request, to: helper, as: .serve)"))
            == "Name the effect through its machine: asker.effects.name or helper.effects.name.")
        #expect(message(try Fixture.pair(body: "Deliver(asker.effects.request, to: helper, as: .serve, unaccepted: .ignore)"))
            == "Write unaccepted: .discard, or leave the argument out to report the message.")
        #expect(message(try Fixture.pair(parameters: "asker: MachineInPair<Asker>, helper: MachineInPair<Helper>"))
            == "Write @PairBuilder static func pair(first: MachineInPair<First>, second: MachineInPair<Second>, link: PairLink) -> [any PairComponent].")
    }

    @Test("a rule of the pair reads the state of both machines, the link and an earlier let binding")
    func readsRules() throws {
        let pair = try #require(try PairedModelSource.machines(in: Fixture.pair(body: Fixture.wires + "\n" + """
            let waiting = asker.state.pending == 1
            Always("QuietMeansServed") { !link.isQuiet || !waiting || helper.state.served > 0 }
            Reachable("bothBusy") { waiting && helper.state.served == 2 }
            LeadsTo("AnswerArrives", waiting, asker.state.pending == 0)
            """)))
        let queues: Set<String> = ["$swiftTLA.queue.asker", "$swiftTLA.queue.helper"]

        #expect(pair.wires.count == 2)
        #expect(pair.invariants.map(\.name) == ["QuietMeansServed"])
        #expect(pair.invariants.first?.body.freeVariableNames == queues.union(["askerPending", "helperServed"]))
        #expect(pair.reachabilityProperties.map(\.name) == ["bothBusy"])
        #expect(pair.reachabilityProperties.first?.body.freeVariableNames == ["askerPending", "helperServed"])
        #expect(pair.temporalProperties.map(\.name) == ["AnswerArrives"])
        #expect(pair.temporalProperties.first?.expr.predicates.map(\.freeVariableNames) == [["askerPending"], ["askerPending"]])
        // The rules reach the combined model beside the built-in checks.
        #expect(try pair.combined().invariants.map(\.name) == ["QuietMeansServed", "NoUnacceptedMessage", "NoQueueOverfill"])
    }

    @Test("Two pair rules use one reached library instance and require its linked declaration")
    func linksHelpersInOuterRules() throws {
        let source = Fixture.pairSource(body: Fixture.wires + "\n" + """
            Always("PendingBound") { NestedInnerLibrary.inner(asker.state.pending > helper.state.served) }
            Always("AnswersBound") { NestedInnerLibrary.inner(asker.state.answers > helper.state.served) }
            """)
        let model = try CompiledModel(source: source, declarationNamed: "AskAndServe",
            linked: TLAStandardLibrary.linked + [NestedInnerLibrary.self])
        #expect(model.parsedSpecification.moduleInstances.map(\.name) == ["NestedInnerLibrary"])
        let bundle = try model.render().tlaBundle
        try bundle.validateDeclaredClosure()
        #expect(bundle.imports.map(\.name) == ["NestedInnerLibrary"])
        let lines = bundle.tla.split(separator: "\n")
        #expect(lines.filter { $0 == "NestedInnerLibrary == INSTANCE NestedInnerLibrary" }.count == 1)
        let pending = try #require(lines.first { $0.hasPrefix("PendingBound == ") })
        let answers = try #require(lines.first { $0.hasPrefix("AnswersBound == ") })
        #expect(pending.contains("NestedInnerLibrary!inner(") && pending.contains("askerPending") && pending.contains("helperServed"))
        #expect(answers.contains("NestedInnerLibrary!inner(") && answers.contains("askerAnswers") && answers.contains("helperServed"))

        do {
            _ = try CompiledModel(source: source, declarationNamed: "AskAndServe")
            Issue.record("Expected the rule's unlinked helper call to fail")
        } catch let diagnostic as SourceParseDiagnostic {
            #expect(diagnostic.source.contains("NestedInnerLibrary.inner(asker.state.pending > helper.state.served)"))
        }
    }

    @Test("an enum case in a rule belongs to the model whose field it is compared with")
    func readsEnumRule() throws {
        let pair = try #require(try PairedModelSource.machines(in: Fixture.pair(
            members: [Fixture.phasedAsker, Fixture.phasedHelper],
            body: """
                Deliver(asker.effects.request, to: helper, as: .serve)
                Deliver(helper.effects.reply, to: asker, as: .answered)
                Always("BusyMeansAsked") { helper.state.phase != .busy || asker.state.phase == .waiting }
                """)))

        #expect(pair.invariants.first?.body == .or(
            .notEqual(.variable("helperPhase"), .value(.string("busy"))),
            .equal(.variable("askerPhase"), .value(.string("waiting")))))
    }

    @Test("a rule may read only the state of the pair, and only the supported kinds of rule are read")
    func unsupportedRules() throws {
        #expect(message(try Fixture.pair(body: #"Always("Typo") { asker.state.pendng == 1 }"#))
            == "'asker_pendng' is not a state field of the pair that a rule can read.")
        #expect(message(try Fixture.pair(body: #"Eventually("Served") { helper.state.served == 2 }"#))
            == "A pair reads Deliver, Always, Invariant, Reachable, LeadsTo and let. 'Eventually' is not one of them.")
    }
}
