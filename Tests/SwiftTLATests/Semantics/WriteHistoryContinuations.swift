import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct WriteHistoryContinuations {
    var prefix: Int = 0
    var value: Int = 0
    var suffix: String = ""
    var limit: Int = Int.max

    @Action("infallible") mutating func infallible() {
        prefix = 3
        suffix = "written"
    }

    @Action("lastWrite") mutating func lastWrite() {
        value = limit + 1
    }

    @Action("middle") mutating func middle(@In(0...1) delta: Int) {
        prefix = 3
        value = limit + delta
        suffix = "written"
    }
}
