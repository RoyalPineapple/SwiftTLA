import SwiftTLA
import SwiftTLAMacros

@TLAName("Clock") @TLAModel
public struct ClockModel {
    private(set) public var hour: Int = #anyOf(0...23)
    private(set) public var minute: Int = #anyOf(0...59)
    private(set) public var second: Int = #anyOf(0...59)

    @Process private static func clock() async throws {
        while true { try await tick() }
    }

    @Step private mutating func tick() {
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

    @Invariant var validTime: Bool {
        (0...23).contains(hour) && (0...59).contains(minute) && (0...59).contains(second)
    }
}

