import SwiftTLAGateCore
import Testing

/// An output case may carry its values without labels, as an ordinary Swift enum case does. The record names them
/// `value0`, `value1`, ..., as it names the values of any other enum case without labels.
struct UnlabeledOutputGateTests {
    @Test func anUnlabeledOutputIsRead() throws {
        let result = Gate.check(source: """
            import SwiftTLA

            @TLAModel
            struct Sensor {
                @Outputs enum Output { case read(Int), pair(Int, Bool) }

                private(set) var reading = 0

                @Action mutating func sample() throws {
                    try #when(reading < 2)
                    reading += 1
                    outputs.read(reading)
                    outputs.pair(reading, true)
                }
            }
            """, file: "Sensor.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let tla = try #require(result.models.first).exported().tla
        #expect(tla.contains("value0"), "\(tla)")
        #expect(tla.contains("value1"), "\(tla)")
    }

    @Test func aCaseLabelsAllItsValuesOrNone() {
        let result = Gate.check(source: """
            import SwiftTLA

            @TLAModel
            struct Sensor {
                @Outputs enum Output { case pair(Int, done: Bool) }

                private(set) var reading = 0

                @Action mutating func sample() throws {
                    reading += 1
                }
            }
            """, file: "Sensor.swift")
        #expect(Set(result.diagnostics.map(\.message)) == ["Label all the values of a case, or leave them all unlabelled."])
    }
}

extension UnlabeledOutputGateTests {
    @Test(arguments: [
        "case sent(a: Bool), sent(b: Bool)",
        "case sent(items: [Int])\ncase sent(note: String)"
    ])
    func overloadedOutputNames(_ cases: String) throws {
        let source = """
        @TLAModel struct Sender {
            @Outputs enum Output: Sendable { \(cases) }
            private(set) var stage = 0
            @Action mutating func begin() { stage = 1 }
        }
        """
        let result = Gate.check(source: source, file: "Sender.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.map(\.message) == [
            "Give each @Outputs case a distinct name. Swift cannot match overloaded cases named `sent` by argument label."
        ])
        let diagnostic = try #require(result.diagnostics.first)
        #expect(diagnostic.span.file == "Sender.swift")
        let bytes = Array(source.utf8)
        #expect(String(decoding: bytes[diagnostic.span.utf8], as: UTF8.self) == "sent")
        #expect(String(decoding: bytes[..<diagnostic.span.utf8.lowerBound], as: UTF8.self).contains("sent("))
    }

    @Test func distinctOutputNamesWithIdenticalPayloadTypes() {
        let result = Gate.check(source: """
            @TLAModel struct Sender {
                @Outputs enum Output: Sendable { case sent(a: Bool), received(b: Bool) }
                private(set) var stage = 0
                @Action mutating func begin() {
                    outputs.sent(a: true)
                    outputs.received(b: false)
                    stage = 1
                }
            }
            """, file: "Sender.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
        #expect(result.models.count == 1)
    }
}
