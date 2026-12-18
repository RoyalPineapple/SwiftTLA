import Foundation
import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "Clock")
public struct ClockModel {
    private(set) public var hour: Int = anyOf(0...23)
    private(set) public var minute: Int = anyOf(0...59)
    private(set) public var second: Int = anyOf(0...59)

    public static var initial: State { .init(hour: 0, minute: 0, second: 0) }

    @Process("clock") private static func clock() async throws {
        while true { try await tick() }
    }

    private mutating func tick() {
        if second < 59 {
            second += 1
        } else {
            second = 0
            if minute < 59 {
                minute += 1
            } else {
                minute = 0
                hour = hour == 23 ? 0 : hour + 1
            }
        }
    }

    @Invariant("validTime") var validTime: Bool {
        (0...23).contains(hour) && (0...59).contains(minute) && (0...59).contains(second)
    }
}

public enum ClockChecks {
    public static let clockSafety = ClockModel.Machine.ValidationScenario.run(
        "clockSafety", checking: [.validTime]
    )
    public static let midnightRollover = ClockModel.Machine.Expect(
        "midnightRollover", sending: .tick,
        from: .init(hour: 23, minute: 59, second: 59),
        toProduce: .init(hour: 0, minute: 0, second: 0)
    )
    public static let clockCorrectness = ClockModel.Machine.ValidationScenario.run(
        "clockCorrectness", checking: [.validTime], expectations: [midnightRollover]
    )
}
