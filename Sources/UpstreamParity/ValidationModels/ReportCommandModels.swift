import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct ReportCommandHistory {
    private(set) var phase = 0
    private(set) var history = 0

    @Action mutating func advance() throws {
        try #when(history < 2)
        phase = 1 - phase
        history += 1
    }

    @Invariant var historyBelowTwo: Bool { history < 2 }
    @Invariant var historyAtZero: Bool { history == 0 }
    @Invariant var phaseIsBit: Bool { phase == 0 || phase == 1 }
    @StateView var phaseKey: Int { phase }
}

@TLAModel
package struct ReportCommandClock {
    private(set) var hour = 23
    private(set) var minute = 59
    private(set) var second = 59

    @Action mutating func tick() throws {
        try #when(minute == 59 && second == 59)
        hour = 23
        minute = 0
        second = 0
    }

    @Invariant var validTime: Bool {
        (0...23).contains(hour) && (0...59).contains(minute) && (0...59).contains(second)
    }
}
