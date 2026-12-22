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
