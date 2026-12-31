import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A model's owned members are carried into its TLA+: one record variable per member, named like
/// the Swift property; the member's actions written out where they are called; and its outputs
/// handled right after the call returns, in the same step. A model with members keeps no outputs.
struct OwnedMemberExportTests {
    static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("CheckFixtures/OwnedMemberExportFixtures.swift")

    static func read(replacing original: String = "", with mutant: String = "", copies: [String: Int] = [:]) throws -> Gate.Result {
        let source = try String(contentsOf: file, encoding: .utf8)
        let input = original.isEmpty ? source : source.replacingOccurrences(of: original, with: mutant)
        try #require(original.isEmpty || input != source, "the mutation did not apply")
        return Gate.check(source: input, file: file.path, copies: copies)
    }

    static func model(_ name: String, copies: [String: Int] = [:]) throws -> Model {
        let result = try read(copies: copies)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == name })
    }

    static func refusals(replacing original: String, with mutant: String) throws -> [String] {
        try read(replacing: original, with: mutant).diagnostics.map(\.message)
    }

    @Test func membersBecomeRecordVariables() throws {
        let tla = try Self.model("ExportDoorbell").exported().tla
        #expect(tla.contains("VARIABLES bell, chime\n"))
        #expect(tla.contains("/\\ bell = [rings |-> 0]"))
        #expect(!tla.contains("requestedEffects"))
        // The member's claims come along under the member's name.
        #expect(try Self.model("TallyWatcher").exported().tla.contains("tally_atMostTwo == tally.count <= 2"))
    }

    @Test func aMissingHandlerIsRefused() throws {
        let messages = try Self.refusals(replacing: "    @Outputs(of: \\Self.chime)\n", with: "")
        #expect(messages.contains("`chime` has outputs: take them in an `@Outputs(of: \\Self.chime)` method."), "\(messages)")
    }

    @Test func ownedOutputCycleThroughAHelper() throws {
        func read(answer: String) -> Gate.Result {
            Gate.check(source: #"""
            @TLAModel
            struct Repeater {
                @Outputs
                enum Output: Hashable, Sendable {
                    case said
                }

                private(set) var heard = 0

                @Action mutating func hear() {
                    heard = (heard + 1) % 2
                    outputs.said()
                }
            }

            @TLAModel
            struct EchoingPair {
                @Owned private(set) var left = Repeater()
                @Owned private(set) var right = Repeater()

                @Action mutating func start() {
                    left.hear()
                }

                @Outputs(of: \Self.left)
                private mutating func leftSaid(_ output: Repeater.Output) {
                    switch output {
                    case .said: right.hear()
                    }
                }

                @Outputs(of: \Self.right)
                private mutating func rightSaid(_ output: Repeater.Output) {
                    switch output {
                    case .said: \#(answer)
                    }
                }

                /// The loop also runs through the model's own methods.
                private mutating func relay() {
                    left.hear()
                }
            }
            """#, file: "Echo.swift")
        }
        let accepted = read(answer: "break")
        try #require(accepted.diagnostics.isEmpty, "\(accepted.diagnostics)")
        let pair = try #require(accepted.memberRecords.first { $0.name == "EchoingPair" })
        #expect(accepted.effects[pair.key]?.operations["start"]?.outputs == 0)

        let refused = read(answer: "relay()")
        let cycle = try #require(refused.diagnostics.first { $0.message.contains("In EchoingPair, owned members answer each other without end") })
        #expect(cycle.span.file == "Echo.swift")
        #expect(cycle.message.contains("left says .said, taken at Echo.swift:"))
        #expect(cycle.message.contains("which calls right.hear()"))
        #expect(cycle.message.contains("right says .said, taken at Echo.swift:"))
        #expect(cycle.message.contains("which calls left.hear()"))
        #expect(!refused.memberRecords.contains { $0.name == "EchoingPair" })
    }

    @Test func handlersThatCallEachOtherForeverAreRefused() throws {
        let original = "case .chimed(let count): outputs.chimed(count: count)"
        let result = try Self.read(replacing: original, with: "case .chimed: try bell.press()")
        let loop = try #require(result.diagnostics.first { $0.message.hasPrefix("In ExportDoorbell, owned members answer each other without end") },
                                "\(result.diagnostics)")
        let source = try String(contentsOf: Self.file, encoding: .utf8)
        let taken = try #require(source.components(separatedBy: "\n").firstIndex { $0.contains("case .ring: try chime.hear()") })
        #expect(loop.line == taken + 1, "\(loop)")
        #expect(loop.message.contains("bell says .ring, taken at \(Self.file.path):\(taken + 1), which calls chime.hear()"), "\(loop)")
        #expect(loop.message.contains("chime says .chimed"), "\(loop)")
        #expect(loop.message.contains("which calls bell.press()"), "\(loop)")
        #expect(loop.description.hasPrefix("\(Self.file.path):\(taken + 1):"), "\(loop)")
    }

    /// A request and its answer end: the gate carries only the case that takes each output, as the rule follows it.
    @Test func aRequestAndItsAnswerAreKept() throws {
        let tla = try Self.model("AnsweringHolder").exported().tla
        #expect(tla.contains("asker"), "\(tla)")
    }

    @Test func aMemberChangesOnlyThroughItsActions() throws {
        let messages = try Self.refusals(replacing: "try tally.tick()", with: "tally.count += 1")
        #expect(messages.contains("`tally` is a member: change it through its own actions."), "\(messages)")
    }

    /// A member's action is written out inside its owner's, so each field it sets is a write to the
    /// owner's record of it, and each later read of a field reads that record. Copying each write into
    /// the next read and write doubled the text at every field. Each such write is now named once.
    @Test func aMemberThatSetsManyFieldsStaysSmall() throws {
        let fields = (1...12).map { "f\($0)" }
        let source = """
            @TLAModel struct Panel {
            \(fields.map { "    private(set) var \($0) = 0" }.joined(separator: "\n"))
                @Action mutating func set() {
                    f1 = 1
            \(fields.dropFirst().enumerated().map { "        \($1) = f\($0 + 1) + 1" }.joined(separator: "\n"))
                }
            }
            @TLAModel struct Board {
                @Owned private(set) var panel = Panel()
                @Action mutating func press() { panel.set() }
            }
            """
        let result = Gate.check(source: source, file: "Board.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let tla = try #require(result.models.first { $0.name.swift == "Board" }).exported().tla
        let press = try #require(tla.components(separatedBy: "\n\n").first { $0.hasPrefix("press ==") })
        #expect(press.count < 2_000, "\(press.count) characters")
        #expect(press.contains(#"\E __write"#))
    }
}

extension CheckedOutputTLCTests {
    /// Hand-derived: a press rings the bell and the chime hears it in the same step.
    @Test func ownedMembersStepTogether() throws {
        let model = try OwnedMemberExportTests.model("ExportDoorbell")
        let state = { (n: Int) in "bell=[rings|->\(n)],chime=[heard|->\(n)]" }
        let found = try graph(model, count: 3)
        #expect(found == Set([state(0), "\(state(0)) -press-> \(state(1))", "\(state(1)) -press-> \(state(2))"]))
        #expect(try found == composed("ExportDoorbell", found))
        print("Semantic probe · owned-members-step-together · TLC=three states, exact labeled edges")
    }

    /// Hand-derived: the tally says `ticked` before it counts, and the watcher, taking the output
    /// after the tick returns, sees the new count.
    @Test func handlerRunsAfterTheCallReturns() throws {
        let model = try OwnedMemberExportTests.model("TallyWatcher")
        let state = { (n: Int) in "seen=\(n),tally=[count|->\(n)]" }
        let found = try graph(model, count: 3)
        #expect(found == Set([state(0), "\(state(0)) -tick-> \(state(1))", "\(state(1)) -tick-> \(state(2))"]))
        #expect(try found == composed("TallyWatcher", found))
        print("Semantic probe · owned-handler-after-return · TLC=three states, exact labeled edges")
    }

    /// Hand-derived: the holder answers the asker's question by calling it again, and counts the answer, all in the
    /// one step of the ask.
    @Test func requestAndAnswerEndInOneStep() throws {
        let model = try OwnedMemberExportTests.model("AnsweringHolder")
        let state = { (n: Int) in "asker=[asked|->\(n),answered|->\(n)],heard=\(n)" }
        #expect(try graph(model, count: 3) == Set([state(0), "\(state(0)) -ask-> \(state(1))", "\(state(1)) -ask-> \(state(2))"]))
        print("Semantic probe · owned-request-and-answer · TLC=three states, exact labeled edges")
    }
}
