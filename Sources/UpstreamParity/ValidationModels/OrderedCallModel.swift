import SwiftTLA
import SwiftTLAMacros

@TLAName("OrderedCall") @TLAModel
package struct OrderedCallModel {
    private(set) package var input = 0
    private(set) package var output = 0

    @TLAName("OrderedCall") @Process
    private static func run() async throws {
        try await start()
        try await copy(7)
        try await finish()
    }

    @Step private mutating func start() {
        input = 7
    }

    private mutating func copy(_ value: Int) async {
        await write(value)
    }

    @TLAName("enter")
    @Step private mutating func write(_ value: Int) { output = value }

    // `finished` names the position after the process function returns, so the step keeps that name only formally.
    @TLAName("finished") @Step private func finish() {}
}

package enum OrderedCallChecks {
    package static let complete = OrderedCallModel.Machine.ValidationScenario.run("Complete", checking: [])
}
