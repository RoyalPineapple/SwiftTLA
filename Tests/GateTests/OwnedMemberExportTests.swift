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
        .appendingPathComponent("SwiftTLATests/Semantics/OwnedMemberExportFixtures.swift")

    static func read(replacing original: String = "", with mutant: String = "") throws -> Gate.Result {
        let source = try String(contentsOf: file, encoding: .utf8)
        let input = original.isEmpty ? source : source.replacingOccurrences(of: original, with: mutant)
        try #require(original.isEmpty || input != source, "the mutation did not apply")
        return Gate.check(source: input, file: file.path)
    }

    static func model(_ name: String) throws -> Model {
        let result = try read()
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

    @Test func handlersThatCallEachOtherForeverAreRefused() throws {
        let messages = try Self.refusals(replacing: "case .chimed(let count): outputs.chimed(count: count)",
                                         with: "case .chimed: try bell.press()")
        #expect(messages.contains { $0.hasPrefix("Outputs of owned members answer each other in a loop") }, "\(messages)")
    }

    @Test func aMemberChangesOnlyThroughItsActions() throws {
        let messages = try Self.refusals(replacing: "try tally.tick()", with: "tally.count += 1")
        #expect(messages.contains("`tally` is a member: change it through its own actions."), "\(messages)")
    }

    @Test func aLinkedMemberIsNotExportedYet() throws {
        let messages = try Self.refusals(replacing: "@Owned private(set) var chime = ExportChime()",
                                         with: "@Linked var chime = ExportChime()")
        #expect(messages.contains("A `@Linked` member is not exported to TLA+ yet."), "\(messages)")
    }
}

extension CheckedOutputTLCTests {
    /// Hand-derived: a press rings the bell and the chime hears it in the same step.
    @Test func ownedMembersStepTogether() throws {
        let model = try OwnedMemberExportTests.model("ExportDoorbell")
        let state = { (n: Int) in "bell=[rings|->\(n)],chime=[heard|->\(n)]" }
        #expect(try graph(model, count: 3) == Set([state(0), "\(state(0)) -press-> \(state(1))", "\(state(1)) -press-> \(state(2))"]))
        print("Semantic probe · owned-members-step-together · TLC=three states, exact labeled edges")
    }

    /// Hand-derived: the tally says `ticked` before it counts, and the watcher, taking the output
    /// after the tick returns, sees the new count.
    @Test func handlerRunsAfterTheCallReturns() throws {
        let model = try OwnedMemberExportTests.model("TallyWatcher")
        let state = { (n: Int) in "seen=\(n),tally=[count|->\(n)]" }
        #expect(try graph(model, count: 3) == Set([state(0), "\(state(0)) -tick-> \(state(1))", "\(state(1)) -tick-> \(state(2))"]))
        print("Semantic probe · owned-handler-after-return · TLC=three states, exact labeled edges")
    }
}
