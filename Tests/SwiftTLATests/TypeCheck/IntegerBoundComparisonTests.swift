import Testing

/// A comparison with the largest integer compiles and keeps its meaning.
struct IntegerBoundComparisonTests {
    /// Swift decides `x <= 9223372036854775807` at compile time and reports the dead branch,
    /// which is an error when warnings are errors. The emitter writes the bound through an
    /// opaque function instead.
    @Test("A model that compares a field with Int.max compiles without warnings and runs")
    func comparisonWithTheLargestIntegerCompilesAndRuns() throws {
        let result = try runExternalGeneratedConsumer(#"""
        import SwiftTLA
        import SwiftTLAMacros

        @TLAModel
        struct BoundComparisonModel {
            private static let maximum = 9_223_372_036_854_775_807
            private(set) var value = 3

            @TLAName("program") @Process private static func run() async throws {
                while true { try await tick() }
            }

            @TLAName("tick") @Step private mutating func tick() throws {
                if value <= Self.maximum && value < 5 {
                    value += 1
                } else if value > Self.maximum {
                    value = 0
                } else {
                    try #when(false)
                }
            }
        }

        @main
        struct BoundComparisonCheck {
            static func main() throws {
                var machine = try BoundComparisonModel.Machine.makeMachine()
                try machine.step(.tick)
                precondition(machine.state.value == 4)
                print("BOUND 4")
            }
        }
        """#)
        #expect(result.status == 0, "\(result.output)")
        #expect(result.output.contains("BOUND 4"))
    }
}
