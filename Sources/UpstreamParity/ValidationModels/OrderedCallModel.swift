import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "OrderedCall")
package struct OrderedCallModel {
    package var input = 0
    package var output = 0

    @Process("OrderedCall")
    static func run() async throws {
        try await start()
        try await copy(7)
        try await finish()
    }

    mutating func start() {
        input = 7
    }

    mutating func copy(_ value: Int) async {
        await write(value)
    }

    @TLAName("enter")
    mutating func write(_ value: Int) { output = value }

    // `finished` names the position after the process function returns, so the step keeps that name only formally.
    @TLAName("finished") func finish() {}
}

package enum OrderedCallChecks {
    package static let complete = OrderedCallModel.Machine.ValidationScenario.run("Complete", checking: [])
}
