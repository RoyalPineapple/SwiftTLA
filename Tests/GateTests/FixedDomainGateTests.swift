import SwiftTLAGateCore
import Testing

/// A domain that fairness for each participant or a setting ranges over is fixed: it cannot read the model's state.
struct FixedDomainGateTests {
    static func refusal(_ source: String, model: String) throws -> (message: String, text: String, line: Int) {
        let result = Gate.check(source: source, file: "\(model).swift")
        #expect(!result.models.contains { $0.name.swift == model })
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        return (diagnostic.message, String(decoding: Array(source.utf8)[diagnostic.span.utf8], as: UTF8.self), diagnostic.line)
    }

    @Test(arguments: ["@Fair", "@Fair(.strong)", "@Fair(.each)", "@Fair(.strong, .each)"])
    func aFairActionRefusesValuesThatReadState(_ mark: String) throws {
        let (message, text, line) = try Self.refusal("""
            @TLAModel struct MutableFairness {
                private(set) var value = 1
                \(mark) @Action mutating func select(@In(1...value) member: Int) { value = member }
            }
            """, model: "MutableFairness")
        #expect(message == Gate.fixedFairnessDomain("member"))
        #expect(text.hasPrefix("@In(1...value) member"))
        #expect(line == 3)
    }

    @Test func aFairActionRefusesValuesThatReadStateThroughAProperty() throws {
        let (message, text, line) = try Self.refusal("""
            @TLAModel struct DrainingFairness {
                private(set) var left = 2
                var upTo: ClosedRange<Int> { 1...max(left, 1) }
                @Fair @Action mutating func take(@In(\\Self.upTo) k: Int) throws { try #when(left > 0 && k <= left); left -= k }
            }
            """, model: "DrainingFairness")
        #expect(message == Gate.fixedFairnessDomain("k"))
        #expect(text.hasPrefix("@In(\\Self.upTo) k"))
        #expect(line == 4)
    }

    @Test func aFairnessGroupRefusesAPopulationThatReadsState() throws {
        let (message, text, line) = try Self.refusal("""
            @TLAModel struct MutableGroup {
                private(set) var value = 1
                @Action mutating func select(@In(1...2) member: Int) { value = member }
                @Fairness func progress(@In(1...value) person: Int) -> FairnessRule<Action> {
                    .weak(anyOf: [.select(member: person)])
                }
            }
            """, model: "MutableGroup")
        #expect(message == "The population of a fairness group stays fixed.")
        #expect(text.hasPrefix("@Fairness func progress"))
        #expect(line == 4)
    }

    @Test(arguments: ["@In(0...value)", #"@In(\Self.values)"#])
    func aSettingDomainCannotReadState(_ mark: String) throws {
        let (message, text, line) = try Self.refusal("""
            @TLAModel struct MutableSetting {
                private(set) var value = 2
                private(set) var values: Set<Int> = [1, 2]
                \(mark) let limit: Int
                @Action mutating func up() throws { try #when(value < limit); value += 1 }
            }
            """, model: "MutableSetting")
        #expect(message == "A setting's domain reads only constants and earlier settings.")
        #expect(text == mark)
        #expect(line == 4)
    }
}
