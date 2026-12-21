import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct NamedStateHelperCounter {
    private(set) var input = 2
    private(set) var output = 0
    private(set) var toggled = false

    @TLAName("ReadInput")
    private func readInput(_ delta: Int) -> Int { input + delta }

    @TLAName("Run") @Action
    mutating func run() {
        toggled = true
        output = self.readInput(3)
        input = 7
    }
}
