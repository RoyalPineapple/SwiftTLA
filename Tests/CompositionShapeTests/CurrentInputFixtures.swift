import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct GrowingInput {
    private(set) var next = 0

    @Action mutating func take(@In(0...1) value: Int) throws {
        try #when(next == value)
        next = value + 1
    }
}

@TLAModel
struct GrowingHolder {
    @Owned private(set) var lamp = ShelfLamp()
    private(set) var next = 0

    @Action mutating func take(@In(0...1) value: Int) throws {
        try #when(next == value)
        next = value + 1
        lamp.flip()
    }
}
