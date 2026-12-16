// Example ID: generated-machine-bounded-model

import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BoundedCounter {
    var value = 0

    @Process("boundedCounter") mutating func count() async {
        await advance()
    }

    mutating func advance() {
        require(value < 1)
        value += 1
    }
}
