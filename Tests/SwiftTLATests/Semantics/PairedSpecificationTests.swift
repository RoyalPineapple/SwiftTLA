import Foundation
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

/// Native and compiler controls for authored pairs and typed action delivery.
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

    @Test("The pair compiles all authored actions, deliveries, checks and fairness")
    func compiledPairRetainsAuthoredBehavior() throws {
        let read = try syntaxSource(LendingDesk.self, in: "PairedMachineCheckingFixtures.swift")

        #expect(read.diagnostics.isEmpty)
        #expect(read.name == "LendingDesk")
        #expect(read.sourceAtomicSteps.map(\.model.label.name) == [
            "desk_open", "desk_close", "desk_requested", "borrower_request", "borrower_received", "borrower_giveBack",
            "deliver_desk_recall", "discard_desk_recall", "deliver_borrower_request"
        ])
        #expect(read.invariants.map(\.name).contains("HeldBookNeedsOpenDesk"))
        #expect(read.reachabilityProperties.map(\.name).contains("holdsWhileOpen"))
        #expect(read.temporalProperties.map(\.name).contains("RecallArrives"))
        #expect(read.fairness.contains(.weakFairnessActionGroup(["deliver_desk_recall", "discard_desk_recall"])))

        var pair = try LendingDesk.Machine.makeMachine()
        try pair.send(.desk(.open))
        try pair.send(.borrower(.request))
        #expect(pair.state.desk.phase == .open)
        #expect(pair.state.borrower.phase == .waiting)
    }

    @Test("A payload delivery retains the declared receiver action when both cases have the same description")
    func payloadDeliveryUsesDeclaredActionIdentity() throws {
        typealias Pair = MisleadingMeterAndLog
        let record = Pair.Log.Action.record(value: 0)
        let discard = Pair.Log.Action.discard(value: 0)
        try #require(record != discard && record.description == discard.description)
        try #require(Pair.Log.Action.Label.record.rawValue == "StoreReading")
        try #require(Pair.Log.Action.Label.discard.rawValue == "DiscardReading")

        let rendered = try compiledFixture(Pair.self, in: "PairedMachineCheckingFixtures.swift").render()
        #expect(rendered.actions.contains { $0.sourceName == "deliver_meter_reading" })

        var application = try Pair.Machine.makeMachine()
        try application.send(.meter(.tick))
        #expect(application.state.log.previous == 11)
        #expect(application.state.log.last == 12)
    }

    @Test("The source compiler validates the receiver declaration and distinguishes same-typed delivery references")
    func payloadDeliverySourceOwnerAndIdentity() throws {
        let file = testSourceFile("PairedMachineCheckingFixtures.swift")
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

    @Test("The struct pair's wire binds the receiver declaration even when a local uses the same name")
    func structPayloadDeliveryRejectsShadowedOwner() throws {
        let file = testSourceFile("PairedMachineCheckingFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let correct = try CompiledModel(source: source, declarationNamed: "MeterAndLog")
        let rendered = try correct.render()
        #expect(rendered.actions.contains { $0.sourceName == "deliver_meter_reading" })
        let reference = "Deliver(meter.effects.reading, to: log, as: Log.Action.Delivery.record)"
        let following = #"Reachable("readInOrder")"#
        let wire = reference + "\n        " + following
        try #require(source.components(separatedBy: wire).count == 2)
        let changed = source.replacingOccurrences(of: wire, with: "let Log = Redirect.self\n        " + wire)
        do {
            _ = try CompiledModel(source: changed, declarationNamed: "MeterAndLog")
            Issue.record("Expected rejection of the shadowed payload owner")
        } catch let error as SourceParseDiagnostic {
            #expect(error.message.contains("Name a payload action of 'Log.Action'"))
        }
    }

    private static let typedDeliverySource = """
        import SwiftTLA
        import SwiftTLAMacros

        @TLAEffects enum ReadingEffect: Hashable, Sendable { case reading(value: Int) }

        @TLAModel struct TypedDeliveryPair {
            @TLAModel(effects: ReadingEffect.self) struct Meter {
                fileprivate(set) var sent: Bool = false

                @Action mutating func tick() throws {
                    try require(!sent)
                    sent = true
                    effects.reading(value: 1)
                }
            }

            @TLAModel struct Log {
                fileprivate(set) var last: Int = 0

                @Action mutating func record(@In(1...2) value: Int) { last = value }
                @Action mutating func discard(@In(1...2) value: Int) { last = value + 10 }
            }

            @PairBuilder
            static func pair(meter: MachineInPair<Meter>, log: MachineInPair<Log>, link: PairLink) -> [any PairComponent] {
                Deliver(meter.effects.reading, to: log, as: Log.Action.Delivery.record)
            }
        }
        """

    @Test("A formal action name reaches the generated label, native dispatch and formal export",
          arguments: ["@Action", "@SwiftTLAMacros.Action"])
    func payloadDeliveryPreservesFormalActionName(_ marker: String) throws {
        let source = Self.typedDeliverySource.replacingOccurrences(of: "@Action mutating func record(",
            with: "@TLAName(\"StoreReading\") \(marker) mutating func record(")
        try #require(source != Self.typedDeliverySource)
        let compiled = try CompiledModel(source: source, declarationNamed: "TypedDeliveryPair")
        let expected = ["meter_tick", "log_StoreReading", "log_discard", "deliver_meter_reading"]
        #expect(compiled.parsedSpecification.sourceAtomicSteps.map(\.model.label.name) == expected)
        let tla = try compiled.render().tlaBundle.root.tla
        #expect(tla.split(separator: "\n").contains { $0.hasPrefix("log_StoreReading(") && $0.contains("==") })
        #expect(!tla.contains("log_record("))

        let client = """
            import SwiftTLA

            @main struct Client {
                static func main() throws {
                    typealias Pair = TypedDeliveryPair
                    let _: DeliveryAction<Pair.Log.Action, Int> = Pair.Log.Action.Delivery.record
                    precondition(Pair.Log.Action.Label.record.rawValue == "StoreReading")
                    let log = try Pair.Log.Machine.makeMachine()
                    let call = try log.formalCall(for: .record(value: 1))
                    precondition(call == FormalActionCall(name: "StoreReading", arguments: [.int(1)]))
                    var pair = try Pair.Machine.makeMachine()
                    try pair.send(.meter(.tick))
                    precondition(pair.state.log.last == 1)
                }
            }
            """
        let result = try runExternalGeneratedConsumer(files: [("Model.swift", source), ("Client.swift", client)])
        #expect(result.status == 0, "\(result.output)")
    }

    @Test("The payload migration fix targets only the authored reference", arguments: [false, true])
    func payloadDeliveryMigrationFixPreservesSibling(malformedSibling: Bool) throws {
        let file = testSourceFile("PairedMachineCheckingFixtures.swift")
        let baseline = try String(contentsOf: file, encoding: .utf8)
        let legacy = "Receiver.Action.record"
        let replacement = "Receiver.Action.Delivery.record"
        let sibling = "Deliver(receiver.effects.acknowledge, to: sender, as: "
            + (malformedSibling ? ".unknownAction)" : ".accepted)")
        let source = baseline.replacingOccurrences(of: "as: \(replacement)", with: "as: /* wire */ \(legacy)")
            .replacingOccurrences(of: "Deliver(receiver.effects.acknowledge, to: sender, as: .accepted)", with: sibling)
        let range = try #require(source.range(of: legacy))
        let offset = source[..<range.lowerBound].utf8.count
        let declaration = try #require(Parser.parse(source: source).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "QueuePriorityPair" })

        let diagnostic: SourceParseDiagnostic
        do {
            _ = try ModelSourceCompiler.parseAndVerify(declaration)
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
            let pair = try #require(Parser.parse(source: repaired).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
                .first { $0.name.text == "QueuePriorityPair" })
            do {
                _ = try ModelSourceCompiler.parseAndVerify(pair)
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
        let source = Self.typedDeliverySource
        let constructor = "DeliveryAction<Log.Action, Int>(_generated: Log.Action.Label.record, declaring: Log.Action.discard)"
        let client = """
            import SwiftTLA

            @main struct Client {
                static func main() {
                    typealias Log = TypedDeliveryPair.Log
                    let _: DeliveryAction<Log.Action, Int> = Log.Action.Delivery.record
                    let _: DeliveryAction<Log.Action, Int> = Log.Action.Delivery.discard
                    let _ = \(constructor)
                }
            }
            """
        let direct = try runExternalGeneratedConsumer(files: [("Model.swift", source), ("Client.swift", client)])
        try #require(direct.status == 0, "\(direct.output)")

        let authored = source.replacingOccurrences(of: "as: Log.Action.Delivery.record", with: "as: \(constructor)")
        try #require(authored != source)
        do {
            _ = try CompiledModel(source: authored, declarationNamed: "TypedDeliveryPair")
            Issue.record("Expected the authored pair grammar to reject the fabricated action reference")
        } catch let error as SourceParseDiagnostic {
            #expect(error.source == "as: \(constructor)")
        }
    }

    @Test("An action payload outside its declared domain cannot commit in a model or its pair")
    func outOfDomainActionCannotCommit() throws {
        let source = Self.typedDeliverySource
        let client = """
            import SwiftTLA

            @main struct Client {
                static func main() throws {
                    typealias Log = TypedDeliveryPair.Log
                    var machine = try Log.Machine.makeMachine()
                    let original = machine.snapshot
                    let action = Log.Action.discard(value: 3)
                    let enabled = try machine.isEnabled(action)
                    let successors = try machine.successors(for: action)
                    let candidates = try machine.actionCandidates()
                    precondition(!enabled && successors.isEmpty && !candidates.contains(action))
                    do {
                        try machine.send(action)
                        preconditionFailure("An out-of-domain action cannot commit")
                    } catch GeneratedMachineError.noMatchingSuccessor {}
                    precondition(machine.snapshot == original)
                    try machine.send(.record(value: 1))
                    precondition(machine.state.last == 1)

                    var pair = try TypedDeliveryPair.Machine.makeMachine()
                    let pairStart = pair.interleaving.snapshot
                    do {
                        try pair.send(.log(action))
                        preconditionFailure("The pair cannot commit an out-of-domain action")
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

            @TLAModel public struct IndexedLog {
                public typealias Index = Int
                public private(set) var value: Int = 0

                @TLAName("StoreIndexed") @Action public mutating func record(@In(1...2) index: Index) { value = index }
                @Action public mutating func reset() { value = 0 }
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
        let waiting = Fixture.helper.replacingOccurrences(of: "effects.reply()", with: "require(served < 5)\n effects.reply()")

        #expect(failure(members: [Fixture.asker, waiting], body: Fixture.wires)?
            .contains("a wired action whose enabling conditions are all in leading `require(...)` statements") == true)
    }

    @Test("a state field of a type the pair cannot combine is reported")
    func unsupportedStateField() {
        let listed = Fixture.helper.replacingOccurrences(of: "var served: Int = 0", with: "var served: Int = 0\n var seen: [Int] = []")

        #expect(failure(members: [Fixture.asker, listed], body: Fixture.wires)?
            .contains("State field 'seen' of 'Helper' has a type that a pair does not combine yet.") == true)
    }
}
