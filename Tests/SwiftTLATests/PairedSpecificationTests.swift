import Foundation
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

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

    @Test("A payload delivery retains the declared receiver action when both cases have the same description")
    func payloadDeliveryUsesDeclaredActionIdentity() throws {
        typealias Pair = MisleadingMeterAndLog
        let record = Pair.Log.Action.record(value: 0)
        let discard = Pair.Log.Action.discard(value: 0)
        try #require(record != discard && record.description == discard.description)
        try #require(Pair.Log.Action.Label.record.rawValue == "StoreReading")
        try #require(Pair.Log.Action.Label.discard.rawValue == "DiscardReading")

        let source = try syntaxSource(Pair.self, in: "PairedMachineCheckingFixtures.swift")
        let runtime = Pair.spec
        try #require(runtime.diagnostics.isEmpty)
        let sourceWire = try #require(source.sourceAtomicSteps.first { $0.model.label.name == "deliver_meter_reading" })
        let runtimeWire = try #require(runtime.sourceAtomicSteps.first { $0.model.label.name == "deliver_meter_reading" })
        #expect(runtimeWire.model.statements == sourceWire.model.statements)

        var application = try Pair.Machine.makeMachine()
        try application.send(.meter(.tick))
        #expect(application.state.log.previous == 11)
        #expect(application.state.log.last == 12)
    }

    @Test("The source compiler validates the receiver declaration and distinguishes same-typed delivery references")
    func payloadDeliverySourceOwnerAndIdentity() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("PairedMachineCheckingFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let name = "MisleadingMeterAndLog"
        let record = "as: Log.Action.Delivery.record"
        try #require(source.contains(record))

        for (reference, diagnostic) in [
            ("as: Meter.Action.Delivery.record", "Name a payload action of 'Log.Action'"),
            ("as: OtherPair.Log.Action.Delivery.record", "Name the payload action as Receiver.Action.Delivery.name")
        ] {
            do {
                _ = try CompiledModel(source: source.replacingOccurrences(of: record, with: reference), declarationNamed: name)
                Issue.record("Expected the source compiler to reject \(reference)")
            } catch let error as SourceParseDiagnostic {
                #expect(error.message.contains(diagnostic))
            }
        }

        let correct = try CompiledModel(source: source, declarationNamed: name).parsedSpecification
        let changed = try CompiledModel(source: source.replacingOccurrences(of: record, with: "as: Log.Action.Delivery.discard"),
            declarationNamed: name).parsedSpecification
        let correctWire = try #require(correct.sourceAtomicSteps.first { $0.model.label.name == "deliver_meter_reading" })
        let changedWire = try #require(changed.sourceAtomicSteps.first { $0.model.label.name == "deliver_meter_reading" })
        #expect(correctWire.model.statements != changedWire.model.statements)
    }

    private static let aliasDeliverySource = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAEffects enum ReadingEffect: Hashable, Sendable { case reading(value: Int) }

        @TLAModel enum AliasDeliveryPair {
            @TLAModel enum Meter {
                struct State { var sent = false }
                enum Action: String, CaseIterable, Sendable { case tick }
                static var spec: TLASpec {
                    #spec(State.self, actions: Action.self, effects: ReadingEffect.self) { state, effects in
                        Do(Action.tick, when: !state.sent) {
                            state.sent.set(true)
                            effects.reading(value: 1)
                        }
                    }
                }
            }

            @TLAModel enum Log {
                struct State { var last = 0 }
                enum Step: Hashable, Sendable { case record(value: Int) }
                typealias Backup = Step
                static var spec: TLASpec {
                    #spec(State.self, actions: Step.self) { state in
                        Do(Step.Label.record, over: IntRange(1, through: 2)) { value in state.last.set(value) }
                    }
                }
            }

            static var spec: TLASpec {
                #spec(running: Meter.self, Log.self) { meter, log, link in
                    Deliver(meter.effects.reading, to: log, as: Log.Step.Delivery.record)
                }
            }
        }
        """
    private static let aliasDeliveryClient = """
        import SwiftTLA

        @main struct Client {
            static func main() throws {
                let _: DeliveryAction<AliasDeliveryPair.Log.Step, Int> = AliasDeliveryPair.Log.Action.Delivery.record
                precondition(AliasDeliveryPair.Log.Action.Label.record.rawValue == "record")
                var machine = try AliasDeliveryPair.Machine.makeMachine()
                try machine.send(.meter(.tick))
                precondition(machine.state.log.last == 1)
            }
        }
        """

    @Test("A payload wire can name the receiver's synthesized Action alias for its registered Step")
    func payloadDeliveryAcceptsSynthesizedActionAlias() throws {
        let canonicalSource = Self.aliasDeliverySource
        let client = Self.aliasDeliveryClient
        let authorSpelling = "Log.Step.Delivery.record"
        let aliasSpelling = "Log.Action.Delivery.record"
        let aliasSource = canonicalSource.replacingOccurrences(of: authorSpelling, with: aliasSpelling)
        let baseline = try CompiledModel(source: canonicalSource, declarationNamed: "AliasDeliveryPair").parsedSpecification
        let generatedAlias = try runExternalGeneratedConsumer(files: [("Model.swift", canonicalSource), ("Client.swift", client)])
        try #require(generatedAlias.status == 0, "\(generatedAlias.output)")
        let alias = try CompiledModel(source: aliasSource, declarationNamed: "AliasDeliveryPair").parsedSpecification
        #expect(alias.sourceAtomicSteps.map(\.model.statements) == baseline.sourceAtomicSteps.map(\.model.statements))
        let wiredAlias = try runExternalGeneratedConsumer(files: [("Model.swift", aliasSource), ("Client.swift", client)])
        #expect(wiredAlias.status == 0, "\(wiredAlias.output)")

        for invalid in [
            aliasSource.replacingOccurrences(of: aliasSpelling, with: "Meter.Action.Delivery.record"),
            aliasSource.replacingOccurrences(of: aliasSpelling, with: "Log.Backup.Delivery.record"),
            aliasSource.replacingOccurrences(of: "typealias Backup = Step", with: "enum Action { case unrelated }")
        ] {
            do {
                _ = try CompiledModel(source: invalid, declarationNamed: "AliasDeliveryPair")
                Issue.record("Expected rejection of an action path outside the receiver's registered or generated type")
            } catch let error as SourceParseDiagnostic {
                #expect(error.message.contains("Name a payload action of 'Log.Step'."))
            }
        }

        let legacy = aliasSource.replacingOccurrences(of: aliasSpelling, with: "Log.Action.record")
        do {
            _ = try CompiledModel(source: legacy, declarationNamed: "AliasDeliveryPair")
            Issue.record("Expected the synthesized alias's legacy constructor spelling to require migration")
        } catch let error as SourceParseDiagnostic {
            #expect(error.source == "Log.Action.record")
            #expect(error.replacementExpression == aliasSpelling)
        }

        let occupied = legacy.replacingOccurrences(of: "enum Step: Hashable, Sendable {",
            with: "enum Step: Hashable, Sendable { enum Delivery {} \n")
        do {
            _ = try CompiledModel(source: occupied, declarationNamed: "AliasDeliveryPair")
            Issue.record("Expected the occupied name to prevent payload delivery reference generation")
        } catch let error as SourceParseDiagnostic {
            #expect(error.source == "Log.Action.record")
            #expect(error.nextSafeAction == "Rename 'Delivery' in 'Log.Step' to make room for the generated payload references.")
            #expect(error.replacementExpression == nil)
        }
    }

    @Test("A payload wire keeps a registered Step's formal name through the real macros")
    func payloadDeliveryAcceptsRenamedRegisteredStep() throws {
        let source = Self.aliasDeliverySource.replacingOccurrences(of: "case record(value: Int)",
            with: #"@TLAName("StoreReading") case record(value: Int)"#)
        try #require(source != Self.aliasDeliverySource)
        let client = Self.aliasDeliveryClient.replacingOccurrences(of: #"== "record""#, with: #"== "StoreReading""#)
        let accepted = try runExternalGeneratedConsumer(files: [("Model.swift", source), ("Client.swift", client)])
        try #require(accepted.status == 0, "\(accepted.output)")

        let unrelated = source.replacingOccurrences(of: "typealias Backup = Step", with: """
            enum Unrelated { @TLAName("UnrelatedCase") case other }
            typealias Backup = Step
            """)
        let rejected = try runExternalGeneratedConsumer(files: [("Model.swift", unrelated), ("Client.swift", client)])
        try #require(rejected.status != 0, "\(rejected.output)")
        #expect(rejected.output.contains("Use @TLAName on a case of the action enum registered by #spec."), "\(rejected.output)")
    }

    @Test("A qualified action name reaches the generated receiver, runtime builder and formal export")
    func payloadDeliveryPreservesQualifiedActionName() throws {
        let source = Self.aliasDeliverySource.replacingOccurrences(of: "case record(value: Int)",
            with: #"@SwiftTLAMacros.TLAName("StoreReading") case record(value: Int)"#)
        try #require(source != Self.aliasDeliverySource)
        let compiled = try CompiledModel(source: source, declarationNamed: "AliasDeliveryPair")
        let expected = ["meter_tick", "log_StoreReading", "deliver_meter_reading"]
        #expect(compiled.parsedSpecification.sourceAtomicSteps.map(\.model.label.name) == expected)
        let tla = try compiled.render().tlaBundle.root.tla
        #expect(tla.split(separator: "\n").contains { $0.hasPrefix("log_StoreReading(") && $0.contains("==") })
        #expect(!tla.contains("log_record("))

        let client = """
            import SwiftTLA

            @main struct Client {
                static func main() throws {
                    typealias Pair = AliasDeliveryPair
                    precondition(Pair.Log.Step.Label.record.rawValue == "StoreReading")
                    precondition(Pair.spec.diagnostics.isEmpty)
                    precondition(Pair.spec.sourceAtomicSteps.map { $0.model.label.name }
                        == ["meter_tick", "log_StoreReading", "deliver_meter_reading"])

                    let log = try Pair.Log.Machine.makeMachine()
                    let call = try log.formalCall(for: .record(value: 1))
                    precondition(call == FormalActionCall(name: "StoreReading", arguments: [.int(1)]))
                    var pair = try Pair.Machine.makeMachine()
                    try pair.send(.meter(.tick))
                    precondition(pair.state.log.last == 1)
                }
            }
            """
        let result = try runExternalGeneratedConsumer(files: [("Model.swift", source), ("Client.swift", client)], packageInternal: true)
        #expect(result.status == 0, "\(result.output)")
    }

    @Test("The payload migration fix targets only the authored reference", arguments: [false, true])
    func payloadDeliveryMigrationFixPreservesSibling(malformedSibling: Bool) throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("PairedMachineCheckingFixtures.swift")
        let baseline = try String(contentsOf: file, encoding: .utf8)
        let legacy = "Receiver.Action.record"
        let replacement = "Receiver.Action.Delivery.record"
        let sibling = "Deliver(receiver.effects.acknowledge, to: sender, as: "
            + (malformedSibling ? ".unknownAction)" : ".accepted)")
        let source = baseline.replacingOccurrences(of: "as: \(replacement)", with: "as: /* wire */ \(legacy)")
            .replacingOccurrences(of: "Deliver(receiver.effects.acknowledge, to: sender, as: .accepted)", with: sibling)
        let range = try #require(source.range(of: legacy))
        let offset = source[..<range.lowerBound].utf8.count
        let declaration = try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
            .first { $0.name.text == "QueuePriorityPair" })

        let diagnostic: SourceParseDiagnostic
        do {
            _ = try TLASpecVerifier.parseAndVerify(declaration)
            Issue.record("Expected the old constructor reference to require migration")
            return
        } catch let failure as SourceParseDiagnostic {
            diagnostic = failure
        }
        #expect(diagnostic.source == legacy)
        #expect(diagnostic.sourceSpan.location == .utf8Offset(offset))
        #expect(diagnostic.sourceSpan.utf8Length == legacy.utf8.count)
        #expect(diagnostic.nextSafeAction == "Replace this reference with \(replacement).")

        let emitted = parserDiagnostic(diagnostic, in: declaration)
        #expect(emitted.node.trimmedDescription == legacy)
        #expect(emitted.position.utf8Offset == offset)
        try #require(emitted.fixIts.count == 1)
        let edits = try #require(emitted.fixIts.first?.edits)
        try #require(edits.count == 1)
        let edit = try #require(edits.first)
        #expect(edit.range.lowerBound.utf8Offset == offset)
        #expect(edit.range.upperBound.utf8Offset == offset + legacy.utf8.count)
        #expect(edit.replacement == replacement)

        let repaired = source.replacingCharacters(in: range, with: edit.replacement)
        #expect(repaired.contains("as: /* wire */ \(replacement)"))
        #expect(repaired.contains(sibling))
        if malformedSibling {
            let pair = try #require(Parser.parse(source: repaired).statements.compactMap { $0.item.as(EnumDeclSyntax.self) }
                .first { $0.name.text == "QueuePriorityPair" })
            do {
                _ = try TLASpecVerifier.parseAndVerify(pair)
                Issue.record("Expected to diagnose the independently malformed sibling wire")
            } catch let failure as SourceParseDiagnostic {
                #expect(failure.source == sibling)
                #expect(failure.message.contains("'unknownAction' is not an action of 'Sender'"))
                #expect(parserDiagnostic(failure, in: pair).fixIts.isEmpty)
            }
        } else {
            let repairedPair = try CompiledModel(source: repaired, declarationNamed: "QueuePriorityPair").parsedSpecification
            let validPair = try syntaxSource(QueuePriorityPair.self, in: "PairedMachineCheckingFixtures.swift")
            #expect(repairedPair.sourceAtomicSteps.map(\.model.statements) == validPair.sourceAtomicSteps.map(\.model.statements))
        }
    }

    @Test("Swift type checking requires a generated delivery reference with the matching owner and payload order")
    func payloadDeliveryTypeChecksOwnerAndArgumentOrder() throws {
        let reference = "DeliveryAction<First.LogAction, Int, Bool>"
        let client = """
            import SwiftTLA

            enum First { enum LogAction: Hashable, Sendable { case record(value: Int, confirmed: Bool) } }
            enum Second { enum LogAction: Hashable, Sendable { case record(value: Int, confirmed: Bool) } }

            func connect<Receiver: ModelDefinition>(
                _ effect: (Expr<Int>, Expr<Bool>) -> TransitionEffectCall,
                to receiver: MachineInPair<Receiver>,
                as action: \(reference)
            ) -> PairedDelivery where Receiver.Action == First.LogAction {
                Deliver(effect, to: receiver, as: action)
            }

            @main
            struct Client {
                static func main() {}
            }
            """
        let correct = try runExternalGeneratedConsumer(client)
        try #require(correct.status == 0, "\(correct.output)")
        let call = try #require(client.range(of: "Deliver(effect, to: receiver, as: action)"))
        let line = client[..<call.lowerBound].filter { $0 == "\n" }.count + 1
        let otherOwner = "DeliveryAction<Second.LogAction, Int, Bool>"
        let reversedPayload = "DeliveryAction<First.LogAction, Bool, Int>"
        let bareConstructor = client.replacingCharacters(in: call, with: "Deliver(effect, to: receiver, as: First.LogAction.record)")
        for (invalid, source) in [
            ("wrong owner", client.replacingOccurrences(of: reference, with: otherOwner)),
            ("reversed payload", client.replacingOccurrences(of: reference, with: reversedPayload)),
            ("bare constructor", bareConstructor)
        ] {
            let result = try runExternalGeneratedConsumer(source)
            try #require(result.status != 0, "\(invalid)")
            #expect(result.output.split(separator: "\n").contains {
                $0.contains("GeneratedConsumer.swift:\(line):") && $0.contains("error:")
            }, "\(result.output)")
        }
    }

    @Test("The compiler implementation initializer cannot supply an authored payload wire")
    func payloadDeliveryRejectsFabricatedReferenceInAuthoredSource() throws {
        let record = "Do(Step.Label.record, over: IntRange(1, through: 2)) { value in state.last.set(value) }"
        let source = Self.aliasDeliverySource
            .replacingOccurrences(of: "case record(value: Int) }", with: """
                case record(value: Int)
                            case discard(value: Int)
                        }
                """)
            .replacingOccurrences(of: record, with: """
                \(record)
                                Do(Step.Label.discard, over: IntRange(1, through: 2)) { value in state.last.set(value + 10) }
                """)
        try #require(source.contains("Do(Step.Label.discard"))
        let constructor = "DeliveryAction<Log.Step, Int>(_generated: Log.Step.Label.record, declaring: Log.Step.discard)"
        let client = """
            import SwiftTLA

            @main struct Client {
                static func main() {
                    typealias Log = AliasDeliveryPair.Log
                    let _: DeliveryAction<Log.Step, Int> = Log.Step.Delivery.record
                    let _: DeliveryAction<Log.Step, Int> = Log.Step.Delivery.discard
                    let _ = \(constructor)
                }
            }
            """
        let direct = try runExternalGeneratedConsumer(files: [("Model.swift", source), ("Client.swift", client)])
        try #require(direct.status == 0, "\(direct.output)")

        let authored = source.replacingOccurrences(of: "as: Log.Step.Delivery.record", with: "as: \(constructor)")
        try #require(authored != source)
        do {
            _ = try CompiledModel(source: authored, declarationNamed: "AliasDeliveryPair")
            Issue.record("Expected the authored pair grammar to reject the fabricated action reference")
        } catch let error as SourceParseDiagnostic {
            #expect(error.source == "as: \(constructor)")
        }
    }

    @Test("A declared action without a step has no successor in the generated model")
    func declaredActionWithoutStepHasNoSuccessor() throws {
        let source = Self.aliasDeliverySource.replacingOccurrences(
            of: "case record(value: Int) }", with: """
                case record(value: Int)
                            case discard(value: Int)
                        }
                """)
        try #require(source != Self.aliasDeliverySource)
        let client = """
            import SwiftTLA

            @main struct Client {
                static func main() throws {
                    typealias Log = AliasDeliveryPair.Log
                    var machine = try Log.Machine.makeMachine()
                    let original = machine.snapshot
                    let action = Log.Step.discard(value: 1)
                    let enabled = try machine.isEnabled(action)
                    let successors = try machine.successors(for: action)
                    let candidates = try machine.actionCandidates()
                    precondition(!enabled && successors.isEmpty && !candidates.contains(action))
                    do {
                        _ = try machine.formalCall(for: action)
                        preconditionFailure("An action without a step has no formal call")
                    } catch GeneratedMachineError.noMatchingSuccessor {}
                    do {
                        try machine.send(action)
                        preconditionFailure("An action without a step cannot commit")
                    } catch GeneratedMachineError.noMatchingSuccessor {}
                    precondition(machine.snapshot == original)
                    try machine.send(.record(value: 1))
                    precondition(machine.state.last == 1)

                    var pair = try AliasDeliveryPair.Machine.makeMachine()
                    let pairStart = pair.interleaving.snapshot
                    do {
                        try pair.send(.log(action))
                        preconditionFailure("The pair has no delivery step for this action")
                    } catch GeneratedMachineError.noMatchingSuccessor {}
                    precondition(pair.interleaving.snapshot == pairStart)
                    try pair.send(.meter(.tick))
                    precondition(pair.state.log.last == 1)
                }
            }
            """
        let result = try runExternalGeneratedConsumer(files: [("Model.swift", source), ("Client.swift", client)])
        try #require(result.status == 0, "\(result.output)")
    }

    @Test("An external client sees the generated delivery reference for a nested action with a Swift type alias")
    func externalClientUsesGeneratedIndexedDeliveryReference() throws {
        let model = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel public enum IndexedLog {
                public struct State { public var value: Int = 0 }
                public enum Action: Hashable, Sendable {
                    public typealias Index = Int
                    @TLAName("StoreIndexed") case record(index: Index)
                    case reset
                }

                public static var spec: TLASpec {
                    #spec(State.self, actions: Action.self) { state in
                        Do(Action.Label.record, over: IntRange(1, through: 2)) { index in state.value.set(index) }
                        Do(Action.Label.reset) { state.value.set(0) }
                    }
                }
            }
            """
        let client = """
            import SwiftTLA

            public func recordAction() -> DeliveryAction<IndexedLog.Action, Int> { IndexedLog.Action.Delivery.record }

            @main
            struct Client {
                static func main() throws {
                    _ = recordAction()
                    precondition(IndexedLog.Action.Label.record.rawValue == "StoreIndexed")
                    let start = try IndexedLog.Machine.makeMachine()
                    var machine = start
                    try machine.send(.record(index: 2))
                    precondition(machine.state.value == 2)
                    try machine.send(.reset)
                    precondition(machine.snapshot == start.snapshot)
                }
            }
            """
        let result = try runExternalGeneratedConsumer(files: [("IndexedLog.swift", model), ("Client.swift", client)])
        #expect(result.status == 0, "\(result.output)")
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
