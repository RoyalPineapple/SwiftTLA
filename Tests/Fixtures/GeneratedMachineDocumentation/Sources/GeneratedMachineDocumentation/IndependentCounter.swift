import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct IndependentCounter {
    private(set) var value: Int = 0

    @Action mutating func advance() throws {
        try #when(value < 5)
        value += 1
    }
}
