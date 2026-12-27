import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ReplaySignal {
    @Outputs enum Output: Hashable, Sendable {
        case a
        case b
    }

    private(set) var sent = false

    @Action mutating func sayA() {
        sent = true
        outputs.a()
    }

    @Action mutating func sayB() {
        sent = true
        outputs.b()
    }
}

@TLAModel
struct ReplaySignalHolder {
    @Owned private(set) var signal = ReplaySignal()
    @Outputs enum Output: Hashable, Sendable {
        case first
        case second
    }

    @Outputs(of: \Self.signal)
    private mutating func discard(_ output: ReplaySignal.Output) {}

    @Action mutating func choose(reverse: Bool) throws {
        let pick = try #oneOf([false, true])
        if pick == reverse { signal.sayA() } else { signal.sayB() }
    }

    @Action mutating func order() throws {
        let pick = try #oneOf([false, true])
        if pick {
            signal.sayB()
            signal.sayA()
        } else {
            signal.sayA()
            signal.sayB()
        }
    }

    @Action mutating func publish() throws {
        let pick = try #oneOf([false, true])
        signal.sayA()
        if pick {
            outputs.second()
            outputs.first()
        } else {
            outputs.first()
            outputs.second()
        }
    }

    @Action mutating func same() throws {
        let pick = try #oneOf([false, true])
        if pick { signal.sayA() } else { signal.sayA() }
        outputs.first()
        outputs.second()
    }
}
