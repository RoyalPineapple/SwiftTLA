import SwiftTLA
import SwiftTLAMacros
import RelayKit

@TLAModel
struct Chime {
    private(set) var calls = 0

    @Action mutating func ring(loud: Bool) throws(Refusal) -> Bool {
        try #when(calls == 0, "busy")
        calls += 1
        return loud
    }

    @Action mutating func mute() throws(Refusal) -> Bool {
        try #when(calls == 0, "busy")
        calls += 1
        return false
    }

    @Action mutating func clear() throws(Refusal) {
        try #when(calls == 0, "busy")
        calls += 1
    }
}

typealias Exchange = ExchangeOnce<Chime>
