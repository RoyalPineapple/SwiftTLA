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

@TLAModel struct ReadCurrent {
    private(set) var input = 2
    private(set) var output = 0
    @TLAName("Run") @Action mutating func run() throws {
        let change = try #oneOf([true, false])
        if change { input = 7 }
        output = self.relay(3)
    }
    private func relay(_ delta: Int) -> Int { readInput(delta) }
    private func readInput(_ delta: Int) -> Int { input + delta }
    @Invariant var consistent: Bool { output == 0 || output == input + 3 }
}

@TLAModel
struct ReadCurrentStep {
    private(set) var input = 2
    private(set) var output = 0

    @Process private static func run() async throws {
        try await update()
    }

    @TLAName("Run") @Step private mutating func update() throws {
        let change = try #oneOf([true, false])
        if change { input = 7 }
        output = self.relay(3)
    }

    private func relay(_ delta: Int) -> Int { readInput(delta) }
    private func readInput(_ delta: Int) -> Int { input + delta }

    @Invariant var consistent: Bool { output == 0 || output == input + 3 }
}
