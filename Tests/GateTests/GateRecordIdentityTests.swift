import Foundation
import SwiftTLACheckedModel
import SwiftTLAGateCore
import Testing

struct GateRecordIdentityTests {
    @Test func aRecordNamesItsSwiftOwnerAndChangesWithItsDeclaration() throws {
        func records(_ action: String) throws -> [Gate.Record] {
            let input = """
                @TLAModel struct Outer {
                    @TLAName("Renamed") @TLAModel struct Counter {
                        fileprivate(set) var value = 0
                        @Action mutating func reset() { \(action) }
                    }
                    private(set) var enabled = true
                    @Action mutating func stop() { enabled = false }
                }
                """
            let result = Gate.check(source: input, file: "Counters.swift")
            try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
            return result.declarations.map(\.record)
        }
        let current = try records("value = 1")
        #expect(current.map(\.name) == ["Outer", "Outer.Counter"])
        let formatted = try records("/* reset */ value=1")
        #expect(current.map(\.key) == formatted.map(\.key))
        let changed = try records("value = 2")
        #expect(Set(current.map(\.key)).isDisjoint(with: changed.map(\.key)))
    }
}

extension GateRecordIdentityTests {
    @Test func aComparisonKeepsTheCheckedModelAndRejectsAnInvalidFairnessShape() throws {
        let result = Gate.check(source: """
            @TLAModel struct Counter {
                private(set) var value = 0
                @Action mutating func reset() { value = 0 }
            }
            """, file: "Counter.swift")
        try #require(result.diagnostics.isEmpty)
        let model = try #require(result.models.first)
        let bytes = try JSONEncoder().encode(model)
        let decoded = try JSONDecoder().decode(Model.self, from: bytes)
        #expect(decoded == model)
        var object = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        object["nextFairness"] = "weakEach"
        let invalid = try JSONSerialization.data(withJSONObject: object)
        do {
            _ = try JSONDecoder().decode(Model.self, from: invalid)
            Issue.record("Accepted a parameterized fairness promise on parameterless Next")
        } catch let error as Expr.Malformed {
            #expect(error.description == "Next has no parameters")
        }
    }

    @Test func queueOrderCannotAffectTheArtifactDigest() throws {
        var forward = MessageDemand(outputs: OutputCounts.one(3).then(.one(1)).or(.one(2)).then(.any(1)))
        var reverse = forward
        let routes: [MessageDestination] = [.queue(FieldID(2), path: [1]), .requirement("desk"), .queue(FieldID(2), path: [0])]
        for (index, route) in routes.enumerated() { forward.queues[route] = index }
        for (index, route) in routes.enumerated().reversed() { reverse.queues[route] = index }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let bytes = try encoder.encode(forward)
        #expect(try encoder.encode(reverse) == bytes)
        #expect(try JSONDecoder().decode(MessageDemand.self, from: bytes) == forward)
    }
}
