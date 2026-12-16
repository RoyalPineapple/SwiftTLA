#if os(macOS) || os(Linux)
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BuildCheckCounter {
    let violate: Bool
    var count = 0

    @Action("tick") mutating func tick() {
        require(count < 2)
        count += 1
    }

    @Invariant("bounded") var bounded: Bool { !violate || count < 2 }
    @StateView("collapse") var collapse: Int { 0 }
}
#endif
