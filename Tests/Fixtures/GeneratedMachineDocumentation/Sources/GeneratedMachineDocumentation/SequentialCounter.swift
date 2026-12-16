import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SequentialCounter {
    var value = 0

    @Process("counter") mutating func count() async {
        await advance()
    }

    mutating func advance() {
        require(value < 5)
        value += 1
    }
}
