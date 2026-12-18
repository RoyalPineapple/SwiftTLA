import SwiftTLA
import SwiftTLAMacros

/// One independent action writes `count` four times in its first arm. The third write overflows when `limit` is
/// `Int.max`: the authored method then traps, while the export keeps the ordered failure history.
@TLAModel
struct SupersededAssignmentModel {
    private(set) var count: Int = 0
    private(set) var note: Int = 0
    private(set) var flagged: Bool = false
    private(set) var limit: Int = anyOf(Set([9_223_372_036_854_775_806, 9_223_372_036_854_775_807]))

    // Independent steps permit repeated writes. A PlusCal label assigns each target only once.
    @Action("advance") mutating func advance() {
        if count == 0 {
            count = 3
            note = 7
            flagged = true
            count = 4
            count = limit + 1
            count = 6
        } else {
            note = 5
        }
    }
}
