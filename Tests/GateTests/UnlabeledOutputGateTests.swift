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
