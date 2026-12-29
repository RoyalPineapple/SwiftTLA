import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct LinkedCopiesExportTests {
    static func read(_ count: Int, replacing original: String = "", with mutant: String = "") throws -> Gate.Result {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/LinkedHubFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let input = original.isEmpty ? source : source.replacingOccurrences(of: original, with: mutant)
        try #require(original.isEmpty || input != source)
        return Gate.check(source: input, file: file.path, copies: ["lights": count])
    }

    static func hub(_ count: Int, replacing original: String = "", with mutant: String = "") throws -> Model {
        let result = try read(count, replacing: original, with: mutant)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == "LinkedHub" })
    }

    @Test func messagesHaveAnAddress() throws {
        let model = try Self.hub(2)
        let module = try model.exported()
        #expect(model.takes.count == 2)
        for take in model.takes { #expect(take.address?.type == .identifier("HubLight")) }
        for step in model.actions.suffix(2) { #expect(step.fairness == .weakEach) }
        #expect(module.configuration.contains("CONSTANT HubLightIDs = {HubLight1, HubLight2}"))
    }

    @Test func nestedPoolsMustAgreeInEitherOrder() throws {
        let first = "@Owned private(set) var hall = Hall()"
        let second = "@Owned private(set) var room = Room()"
        for (one, two) in [(first, second), (second, first)] {
            let source = """
                @TLAModel struct Bulb {
                    private(set) var on = false
                    @Action mutating func light() { on = true }
                }
                @TLAModel struct Hall {
                    @Linked var bulbs: [MemberID<Bulb>: Bulb] = [:]
                    @Action mutating func add(_ id: MemberID<Bulb>) { $bulbs.insert(Bulb(), forKey: id) }
                }
                @TLAModel struct Room {
                    @Linked var lamps: [MemberID<Bulb>: Bulb] = [:]
                    @Action mutating func add(_ id: MemberID<Bulb>) { $lamps.insert(Bulb(), forKey: id) }
                }
                @TLAModel struct House {
                    \(one)
                    \(two)
                    @Action mutating func install(_ id: MemberID<Bulb>) { hall.add(id) }
                }
                """
            let good = Gate.check(source: source, file: "House.swift", copies: ["bulbs": 2, "lamps": 2])
            try #require(good.diagnostics.isEmpty, "\(good.diagnostics)")
            let house = try #require(good.models.first { $0.name.swift == "House" })
            #expect(house.pools.count == 1)
            #expect(house.takes.count == 2)
            let bad = Gate.check(source: source, file: "House.swift", copies: ["bulbs": 1, "lamps": 2])
            #expect(bad.diagnostics.map(\.message).contains("Two properties hold copies of `Bulb`; give them the same bound."))
        }
    }

    @Test(arguments: ["", ", sender id: MemberID<HubLight>", ", from id: MemberID<LinkedHub>"])
    func handlerNeedsTheSender(_ sender: String) throws {
        let messages = try Self.read(2, replacing: ", from id: MemberID<HubLight>", with: sender).diagnostics.map(\.message)
        #expect(messages.contains("A handler for linked copies takes an output and `from id: MemberID<HubLight>`."), "\(messages)")
    }
}

extension CheckedOutputTLCTests {
    @Test func linkedCopies() throws {
        let one = try graph(LinkedCopiesExportTests.hub(1), count: 9)
        #expect(one.count == 20)
        let two = try graph(LinkedCopiesExportTests.hub(2), count: 81)
        #expect(two.count == 343)
        #expect(try two == composed("LinkedHub", two))
        print("Semantic probe · linked-copies · TLC=81 states and 342 labeled edges for 2 ids")
    }

    @Test func linkedCopyFindings() throws {
        let refuses = try LinkedCopiesExportTests.hub(2, replacing: "func toggle() {", with: "func toggle() throws { try #when(!on)")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, stdout, _) = try runTLC(refuses, in: directory)
        #expect(status != 0)
        #expect(stdout.contains("Invariant NoUnacceptedMessage is violated"), "\(stdout)")
        // A second send waits for room after the first has changed the model, so it no longer builds: it cannot overfill.
        let send = "try $lights[id]?.send(.toggle)"
        let overfills = try LinkedCopiesExportTests.read(2, replacing: send, with: "\(send)\n        \(send)")
        #expect(overfills.diagnostics.map(\.message).contains { $0.hasPrefix("This send waits for room") },
            "\(overfills.diagnostics)")
        print("Semantic probe · linked-copy-findings · TLC=refusal detected; the gate refuses the overfilling send")
    }

    @Test func reinsertingALiveIDKeepsItsQueues() throws {
        let send = "try $lights[id]?.send(.toggle)"
        // The insert comes after the send, which has already queued a message: inserting a live id keeps it.
        let again = try LinkedCopiesExportTests.hub(1, replacing: send, with: "\(send)\n        $lights.insert(HubLight(), forKey: id)")
        let original = try graph(LinkedCopiesExportTests.hub(1), count: 9)
        #expect(try graph(again, count: 9) == original)
        let remove = "$lights.removeValue(forKey: id)"
        let reset = try LinkedCopiesExportTests.hub(1, replacing: remove, with: "\(remove)\n        $lights.insert(HubLight(), forKey: id)")
        let replaced = try graph(reset, count: 9)
        let pair = try #require(original.first { $0.contains(" -pair-> ") })
        let fresh = try #require(pair.components(separatedBy: " -pair-> ").last)
        let resets = replaced.filter { $0.contains(" -unpair-> ") }
        #expect(resets.count == 8)
        #expect(resets.allSatisfy { $0.hasSuffix(" -unpair-> " + fresh) })
        print("Semantic probe · linked-copy-lifetime · TLC=reinsertion preserves the graph, replacement clears both queues")
    }

    @Test func roomForTwoAtOneAddress() throws {
        let roomy = try LinkedCopiesExportTests.hub(1, replacing: "@Linked var", with: "@Linked(capacity: 2) var")
        // Absent, or two light states times three inbox sizes times three outbox sizes.
        let states = try graph(roomy, count: 19)
        #expect(states.count == 52)
        print("Semantic probe · linked-copy-capacity · TLC=19 states and 51 labeled edges with room for two")
    }
}

extension LinkedCopiesExportTests {
    @Test("Every insertion of one copied role has the same declared start")
    func oneDeclaredStart() throws {
        func checked(_ start: String) -> Gate.Result {
            Gate.check(source: """
                @TLAModel struct ChosenReceiver {
                    private(set) var chosen = \(start)
                    @Action mutating func receive() { chosen += 1 }
                }

                @TLAModel struct ChosenServer {
                    @Linked var copies: [MemberID<ChosenReceiver>: ChosenReceiver] = [:]
                    @Action mutating func insert(_ id: MemberID<ChosenReceiver>) throws {
                        try #when($copies[id] == nil)
                        $copies.insert(ChosenReceiver(), forKey: id)
                    }
                }
                """, file: "ChosenServer.swift", copies: ["copies": 2])
        }
        let fixed = checked("1")
        #expect(fixed.diagnostics.isEmpty)
        #expect(fixed.models.contains { $0.name.swift == "ChosenServer" })
        let ambiguous = checked("#anyOf(1...2)")
        #expect(ambiguous.diagnostics.map(\.message) == ["A member that starts with `#anyOf` is not exported to TLA+ yet."])
        #expect(!ambiguous.models.contains { $0.name.swift == "ChosenServer" })
    }
}
