import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct GroupFairnessTests {
    @Test func modelAndGroupPromisesAreIndependent() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Models/GroupFairness.swift")
        let result = Gate.check(source: try String(contentsOf: path, encoding: .utf8), file: path.path)
        let model = try #require(result.models.first, "\(result.diagnostics)")
        let tla = try model.exported().tla
        #expect(model.fairnessGroups.first?.actions == [0, 1])
        #expect(tla.contains("WF_chosen(Next)"))
        #expect(tla.contains("WF_chosen(hands)"))
        #expect(!tla.contains("WF_chosen(left)"))
    }

    @Test func strongFairnessOfEachArgument() throws {
        let source = """
            @TLAModel struct Buttons {
                private(set) var last = 0
                @Fair(.strong, .each) @Action mutating func press(@In(1...2) button: Int) { last = button }
            }
            """
        let result = Gate.check(source: source, file: "Buttons.swift")
        let model = try #require(result.models.first, "\(result.diagnostics)")
        #expect(try model.exported().tla.contains("\\A button \\in 1..2 : SF_last(press(button))"))
    }
}

extension GroupFairnessTests {
    @Test func fairnessFixesTheParticipantAndRangesOverTheRemainingPayload() throws {
        let model = try GateTests.model(#"""
            @TLAModel struct Delivery {
                let people: Set<Int>
                private(set) var last = 0
                @Action mutating func send(@In(\Self.people) person: Int, urgent: Bool) { last = person }
                @Action mutating func skip(@In(\Self.people) person: Int) { last = 0 }
                @Fairness func progress(@In(\Self.people) p: Int) -> FairnessRule<Action> {
                    .strong(anyOf: [.send(person: p), .skip(person: p)])
                }
                @Fairness var required: FairnessRule<Action> { .excluding([.skip]) }
            }
            """#)
        let module = try model.exported()
        #expect(module.tla.contains("\\A participant \\in people : SF_last(progress(participant))"))
        #expect(module.tla.contains("\\E urgent \\in BOOLEAN : send(participant, urgent)"))
        #expect(module.tla.contains("skip(participant)"))
        let profile = try #require(module.checks.profiles.first)
        #expect(module.configuration.contains("SPECIFICATION Spec"))
        #expect(try module.checks.selecting([], checkDeadlock: false, profile: profile).contains("SPECIFICATION required"))
    }

    @Test func preservingAValueRestrictsTheFairActionOnly() throws {
        let model = try GateTests.model("""
            @TLAModel struct Progress {
                private(set) var failed = false
                private(set) var done = false
                @Action mutating func finish() { done = true }
                @Action mutating func fail() { failed = true }
                @Fairness var progress: FairnessRule<Action> { .weak(.next, on: done, preserving: failed) }
            }
            """)
        let tla = try model.exported().tla
        #expect(tla.contains("progress == WF_done(Next /\\ UNCHANGED failed)"))
        #expect(tla.contains("fail =="))
    }

    @Test func separateSettingsAreNotTheSamePopulation() {
        let result = Gate.check(source: #"""
            @TLAModel struct M {
                let workers: Set<Int>
                let all: Set<Int>
                private(set) var last = 0
                @Action mutating func work(@In(\Self.workers) p: Int) { last = p }
                @Fairness func progress(@In(\Self.all) p: Int) -> FairnessRule<Action> {
                    .weak(anyOf: [.work(p: p)])
                }
            }
            """#, file: "Mismatch.swift")
        #expect(result.diagnostics.contains { $0.message.contains("same population") })
    }
}

extension GroupFairnessTests {
    @Test func anActionPromiseCanObserveOnePartOfTheState() throws {
        let model = try GateTests.model(#"""
            @TLAModel struct Transfer {
                private(set) var busy = false
                private(set) var last = 0
                @Fair(.strong, .each, on: \Self.busy)
                @Action mutating func begin(@In(1...2) job: Int) { busy = true; last = job }
            }
            """#)
        let exported = try model.exported()
        #expect(exported.tla.contains("\\A job \\in 1..2 : SF_busy(begin(job))"))
    }
}

extension GroupFairnessTests {
    @Test("The gate rejects a fairness property when the equivalent declaration mark exists", arguments: [
        (".weak(.next)", "Write fairness of the whole model as a mark on the model struct: `@Fair @TLAModel struct Counter`."),
        (".strong(.next)", "Write fairness of the whole model as a mark on the model struct: `@Fair(.strong) @TLAModel struct Counter`."),
        (".weak(.advance)", "Write the fairness of one action as a mark on the action: `@Fair @Action mutating func advance`."),
        (".strong(.advance)", "Write the fairness of one action as a mark on the action: `@Fair(.strong) @Action mutating func advance`."),
        (".weak(.advance, on: count)",
         "Write the fairness of one action as a mark on the action: `@Fair(on: \\Self.count) @Action mutating func advance`."),
        (".weak(.advance, on: self.count)",
         "Write the fairness of one action as a mark on the action: `@Fair(on: \\Self.count) @Action mutating func advance`."),
        (".strong(.advance, on: count)",
         "Write the fairness of one action as a mark on the action: `@Fair(.strong, on: \\Self.count) @Action mutating func advance`.")
    ])
    func rejectsDuplicateDeclarationSpelling(rule: String, diagnostic: String) {
        let source = """
            @TLAModel struct Counter {
                private(set) var count = 0
                @TLAName("Advance") @Action mutating func advance() { count += 1 }
                @Fairness var progress: FairnessRule<Action> { \(rule) }
            }
            """
        let result = Gate.check(source: source, file: "Counter.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message == diagnostic }, "\(result.diagnostics)")
    }
}

extension GroupFairnessTests {
    /// Only a participant of a Bool or plain enum gets a projected promise for each value (gap G36 of the old reader).
    @Test func aProjectedPromiseForEachParticipantRefusesAnIntegerParticipant() throws {
        let (message, text, line) = try FixedDomainGateTests.refusal("""
            @TLAModel struct Counter {
                private(set) var x = 0
                @Action mutating func inc() throws { try #when(x < 2); x += 1 }
                @Fairness func each(@In(1...2) k: Int) -> FairnessRule<Action> { .weak(.inc, on: x + k) }
            }
            """, model: "Counter")
        #expect(message == "A projection parameter ranges over a plain enum or Bool.")
        #expect(text.hasPrefix("@In(1...2) k"))
        #expect(line == 4)
    }
}
