import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "OrderedOverflow")
package struct OrderedOverflowModel {
    package var count = 9_223_372_036_854_775_806
    package var next = 0

    @Process("algorithm", label: "OrderedOverflow")
    mutating func run() async {
        await advance()
    }

    @TLAName("advance") mutating func advance() {
        next = count + 1
        count = next + 1
    }
}
