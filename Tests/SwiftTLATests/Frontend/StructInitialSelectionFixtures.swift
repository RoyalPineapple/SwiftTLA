import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PreferredSelectionFields {
    @TLAName("RightFormal") private(set) var right: Int = #anyOf(0...1)
    private(set) var left: Int = #anyOf(0...1)

    static var initial: State { .init(right: 1, left: 0) }

    @Action mutating func copyRight() {
        left = right
    }
}
