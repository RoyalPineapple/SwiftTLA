import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct GuardedEndlessLoop {
    var value = 0

    @Process("loop", label: "Loop")
    mutating func run() async {
        while true { await advance() }
    }

    mutating func advance() {
        require(value < 1)
        value += 1
    }
}

@TLAModel
struct FinishingLoop {
    var value = 0

    @Process("loop", label: "Loop")
    mutating func run() async {
        while await advance() {}
    }

    mutating func advance() -> Bool {
        if value < 1 {
            value += 1
            return true
        } else {
            return false
        }
    }
}
