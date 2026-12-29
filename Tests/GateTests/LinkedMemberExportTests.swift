import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A linked member's messages are in flight: what the holder sends waits in the member's inbox
/// until the member takes it in a step of its own, and what the member says waits in its outbox
/// until the holder's `@Outputs(of:)` method takes it in a later step of the holder.
struct LinkedMemberExportTests {
    static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("CheckFixtures/LinkedMemberFixtures.swift")

    static func read(replacing original: String = "", with mutant: String = "") throws -> Gate.Result {
        let source = try String(contentsOf: file, encoding: .utf8)
        let input = original.isEmpty ? source : source.replacingOccurrences(of: original, with: mutant)
        try #require(original.isEmpty || input != source, "the mutation did not apply")
        return Gate.check(source: input, file: file.path)
    }

    static func model(_ name: String, replacing original: String = "", with mutant: String = "") throws -> Model {
        let result = try read(replacing: original, with: mutant)
        // A mutation may make another model of the file wrong; only the unmutated file must be clean.
        try #require(!original.isEmpty || result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == name })
    }

    @Test(arguments: ["$chime.heard", "self.$chime.heard", "look($chime.heard)", "($chime).heard"])
    func privateReads(_ read: String) throws {
        let result = try Self.read(replacing: "confirmed == deliveries", with: "\(read) == deliveries")
        #expect(!result.diagnostics.isEmpty)
        #expect(!result.models.contains { $0.name.swift == "LinkedDoorbell" })
    }

    @Test(arguments: ["@Owned @Linked", "@Linked @Owned"])
    func aMemberCannotHaveBothMarks(marks: String) throws {
        let source = """
            @TLAModel struct Bell {
                private(set) var rings = 0
                @Action mutating func ring() { rings += 1 }
            }
            @TLAModel struct Door {
                \(marks) private(set) var bell = Bell()
                private(set) var opened = false
                @Action mutating func open() { opened = true }
            }
            """
        let result = Gate.check(source: source, file: "Door.swift")
        #expect(!result.models.contains { $0.name.swift == "Door" })
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        #expect(diagnostic.message == "A member is @Owned or @Linked, not both.")
        #expect(String(decoding: Array(source.utf8)[diagnostic.span.utf8], as: UTF8.self) == "@Linked")
    }

    @Test func queuesAreVariables() throws {
        let tla = try Self.model("LinkedDoorbell").exported().tla
        #expect(tla.contains("VARIABLES bell, chime, confirmed, deliveries, chime_outbox, chime_inbox\n"))
        #expect(tla.contains("Spec == Init /\\ [][Next]_vars /\\ WF_vars(chimeSaid) /\\ WF_vars(chime_receive)"))
        #expect(tla.contains("NoQueueOverfill == Len(chime_outbox) <= 1 /\\ Len(chime_inbox) <= 1"))
        #expect(try Self.model("RoomyLinkedDoorbell").exported().tla.contains("Len(chime_outbox) <= 2 /\\ Len(chime_inbox) <= 2"))
        #expect(!tla.contains("requestedEffects"))
    }

    /// Each queue's take, without the room check, and the built-in claim that it is possible
    /// whenever the queue holds a message, also for the queues of a member's linked member.
    @Test func refusalIsAnInvariant() throws {
        let module = try Self.model("LinkedDoorbell").exported()
        #expect(module.tla.contains("chime_inbox_takes =="))
        #expect(module.tla.contains("chime_outbox_takes =="))
        #expect(module.tla.contains("""
            NoUnacceptedMessage ==
                /\\ chime_outbox = <<>> \\/ ENABLED chime_outbox_takes
                /\\ chime_inbox = <<>> \\/ ENABLED chime_inbox_takes
            """), "\(module.tla)")
        #expect(module.configuration.contains("INVARIANT NoUnacceptedMessage\n"))
        let house = try Self.model("LinkedDoorbellHouse").exported().tla
        #expect(house.contains("""
            NoUnacceptedMessage ==
                /\\ door.chime_outbox = <<>> \\/ ENABLED door_chime_outbox_takes
                /\\ door.chime_inbox = <<>> \\/ ENABLED door_chime_inbox_takes
            """), "\(house)")
    }

    @Test func aMissingHandlerIsRefused() throws {
        let messages = try Self.read(replacing: "    @Outputs(of: \\Self.$chime)\n", with: "").diagnostics.map(\.message)
        #expect(messages.contains("`$chime` has outputs: take them in an `@Outputs(of: \\Self.$chime)` method."), "\(messages)")
    }

    @Test func separatedDigitsGiveTheActualQueueCapacity() throws {
        let result = try Self.read(replacing: "@Linked(capacity: 2)", with: "@Linked(capacity: 1_0)")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "RoomyLinkedDoorbell" })
        let tla = try model.exported().tla
        #expect(tla.contains("NoQueueOverfill == Len(chime_outbox) <= 10 /\\ Len(chime_inbox) <= 10"))
    }

    @Test func outboxWidthBelongsToThePhysicalEndpoint() throws {
        for (mark, incoming, outgoing) in [("@Linked(capacity: 2, outboxCapacity: 1)", 2, 1),
                                            ("@Linked(outboxCapacity: 3)", 1, 3)] {
            let model = try Self.model("RoomyLinkedDoorbell", replacing: "@Linked(capacity: 2)", with: mark)
            let tla = try model.exported().tla
            #expect(tla.contains("NoQueueOverfill == Len(chime_outbox) <= \(outgoing) /\\ Len(chime_inbox) <= \(incoming)"))
        }
    }

    @Test(arguments: ["@Linked(capacity: 0)", "@Linked(capacity: 0_0)", "@Linked(capacity: -2)",
                      "@Linked(capacity: 1.5)", "@Linked(capacity: 1 + 1)", "@Linked(size: 2)",
                      "@Linked(capacity: 2, outboxCapacity: 0)", "@Linked(outboxCapacity: -1)",
                      "@Linked(outboxCapacity: 1, capacity: 2)", "@Linked(outboxCapacity: 2, outboxCapacity: 3)"])
    func roomIsAPositiveNumber(_ mark: String) throws {
        let result = try Self.read(replacing: "@Linked(capacity: 2)", with: mark)
        let messages = result.diagnostics.map(\.message)
        #expect(messages.contains("Write `@Linked(capacity: n)` with a positive number."), "\(messages)")
        #expect(!result.models.contains { $0.name.swift == "RoomyLinkedDoorbell" })
    }

    @Test func aCapacityFromTheConfigurationIsRefused() throws {
        let result = try Self.read(replacing: "@Linked(capacity: 2)", with: "@Linked(capacity: \\Self.room)")
        let messages = result.diagnostics.map(\.message)
        #expect(messages.contains("A capacity read from the model's Configuration is not supported yet. "
            + "Write the capacity as a number: capacity: 2."), "\(messages)")
        #expect(!result.models.contains { $0.name.swift == "RoomyLinkedDoorbell" })
    }
}

extension CheckedOutputTLCTests {
    /// Render named record fields in canonical order. The linked house holds
    /// nested records and at most one message in each nested queue. Sequences
    /// keep the original message values and order, including in the roomy model.
    /// A member's request argument read after an `if` that writes it: the request leaves from each arm of the
    /// carried turn, so it reads the argument bound in that arm. TLC's graph is held in
    /// Tests/Fixtures/ComposedGraphs; the Swift checker's state count in `ComposedGraphComparisonTests`.
    @Test func aCarriedRequestReadsTheArgumentBoundInItsArm() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/ScopedRequestFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "ScopedRequestOwner" })
        let found = try graph(model, count: 5, projecting: Self.linkedState)
        #expect(try found == composed("ScopedRequestOwner", found))
    }

    /// The clerk holds a link of its own and asks it from its process. The caller's ring reaches it between two of its
    /// process steps, before it has asked: 14 states, the exact labeled edges held in Tests/Fixtures/ComposedGraphs.
    @Test func aMemberHoldingALinkTakesMessagesBetweenItsSteps() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/NestedLinkFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "ClerkCaller" })
        let found = try graph(model, count: 14, projecting: Self.linkedState)
        #expect(try found == composed("ClerkCaller", found))
        print("Semantic probe · nested-link-interleaves · TLC=14 states, the ring taken before the clerk asks")
    }

    /// The chime's note, then the bell handler's, then the press's: `inOrder` holds and `heard` reaches 132.
    @Test func handlerRequestsQueueInCallOrder() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/HandlerOrderFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "OrderChainPanel" })
        let found = try graph(model, count: 11, projecting: Self.linkedState)
        #expect(found.contains { $0.hasSuffix(",heard=132,recorder=[notes|->3],recorder_inbox=<<>>,recorder_outbox=<<>>") })
    }

    /// Each worker copy gets its own weak fairness, and the liveness claim holds.
    @Test func fairCopiesAreFairPerCopy() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/ProcessCopiesFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path, copies: ["workers": 2])
        let model = try #require(result.models.first { $0.name.swift == "FairShift" }, "\(result.diagnostics)")
        #expect(try model.exported().tla.contains(
            "(\\A copyID \\in ShiftWorkerIDs : WF_vars(workers_start(copyID) \\/ workers_finish(copyID)))"))
        #expect(try model.exported().configuration.contains("PROPERTY done\n"))
        _ = try graph(model, count: 14, projecting: Self.linkedState)
    }

    private static func linkedState(_ state: Event.State) throws -> String {
        func normalizeRecord(_ value: String) throws -> String {
            guard value.hasPrefix("[") else { return value }
            let fields = try DirectedStoreGraphTests.record(value).mapValues(normalizeRecord)
            return linkedRecord(fields)
        }
        return try state.bindings.sorted { $0.name < $1.name }.map { binding in
            let value = try normalizeRecord(binding.tla.filter { !$0.isWhitespace })
            return binding.name + "=" + value
        }.joined(separator: ",")
    }

    private static func linkedRecord(_ fields: [String: String]) -> String {
        "[" + fields.sorted { $0.key < $1.key }.map { "\($0.key)|->\($0.value)" }.joined(separator: ",") + "]"
    }

    @Test func linkedMessagesWaitInFlight() throws {
        func state(_ rings: Int, _ door: String, _ heard: Int, _ answer: String) -> String {
            let bell = Self.linkedRecord(["rings": String(rings)])
            let chime = Self.linkedRecord(["heard": String(heard), "accepted": String(heard)])
            let confirmed = heard - (answer == "<<>>" ? 0 : 1)
            return "bell=\(bell),chime=\(chime),chime_inbox=\(door),chime_outbox=\(answer),confirmed=\(confirmed),deliveries=\(confirmed)"
        }
        let doorbell = try graph(LinkedMemberExportTests.model("LinkedDoorbell"), count: 8, projecting: Self.linkedState)
        #expect(doorbell == Self.doorbell(state, prefix: ""))
        #expect(try doorbell == composed("LinkedDoorbell", doorbell))
        // Room for two each way: both rings at the door at once, and both answers waiting at once.
        let roomy = try graph(LinkedMemberExportTests.model("RoomyLinkedDoorbell"), count: 10, projecting: Self.linkedState)
        #expect(try roomy == composed("RoomyLinkedDoorbell", roomy))
        // Held by a house, the doorbell's steps that move the chime's messages are the house's.
        func held(_ rings: Int, _ door: String, _ heard: Int, _ answer: String) -> String {
            let confirmed = String(heard - (answer == "<<>>" ? 0 : 1))
            return "door=" + Self.linkedRecord([
                "bell": Self.linkedRecord(["rings": String(rings)]),
                "chime": Self.linkedRecord(["heard": String(heard), "accepted": String(heard)]),
                "chime_inbox": door, "chime_outbox": answer, "confirmed": confirmed, "deliveries": confirmed
            ])
        }
        let house = try graph(LinkedMemberExportTests.model("LinkedDoorbellHouse"), count: 8, projecting: Self.linkedState)
        #expect(house == Self.doorbell(held, prefix: "door_"))
        print("Semantic probe · linked-messages-in-flight · TLC=eight states with exact labeled edges, ten with room for two, eight held")
    }

    /// Hand-derived, as LinkedMemberTests.checkInterleaves counts it: rings, rings at the door,
    /// heard, the chime's answer waiting. A queue holds one, so a press while a ring waits at the
    /// door is no step, and the chime hears only when no answer of its waits.
    static func doorbell(_ state: (Int, String, Int, String) -> String, prefix: String) -> Set<String> {
        let ring = "<<[hear|-><<>>]>>"
        func said(_ count: Int) -> String { "<<[chimed|->[count|->\(count)]]>>" }
        let s0 = state(0, "<<>>", 0, "<<>>"), s1 = state(1, ring, 0, "<<>>"), s2 = state(1, "<<>>", 1, said(1))
        let s3 = state(2, ring, 1, said(1)), s4 = state(1, "<<>>", 1, "<<>>"), s5 = state(2, ring, 1, "<<>>")
        let s6 = state(2, "<<>>", 2, said(2)), s7 = state(2, "<<>>", 2, "<<>>")
        let receive = prefix + "chime_receive", answer = prefix + "chimeSaid"
        return [s0, "\(s0) -press-> \(s1)", "\(s1) -\(receive)-> \(s2)", "\(s2) -press-> \(s3)", "\(s2) -\(answer)-> \(s4)",
            "\(s3) -\(answer)-> \(s5)", "\(s4) -press-> \(s5)", "\(s5) -\(receive)-> \(s6)", "\(s6) -\(answer)-> \(s7)"]
    }

    /// A chime that hears only once refuses the second ring, which would wait at its door for
    /// good: TLC finds `NoUnacceptedMessage` false, as the Swift check does.
    @Test func refusedMessageIsAFinding() throws {
        let model = try LinkedMemberExportTests.model("LinkedDoorbell", replacing: "        accepted += 1\n        heard += 1\n",
                                                      with: "        try #when(heard < 1)\n        accepted += 1\n        heard += 1\n")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, stdout, _) = try runTLC(model, in: directory)
        #expect(status != 0)
        #expect(stdout.contains("Invariant NoUnacceptedMessage is violated"), "\(stdout)")
        print("Semantic probe · refused-linked-message · TLC=NoUnacceptedMessage violated where the chime refuses a ring")
    }
}
