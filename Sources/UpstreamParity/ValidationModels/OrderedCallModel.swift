import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "OrderedCall")
package struct OrderedCallModel {
    package var input = 0
    package var output = 0

    @Process("OrderedCall")
    static func run() async throws {
        try await start()
        try await finished()
    }

    mutating func start() {
        input = 7
        copy(input)
    }

    @Procedure
    @TLAName("enter")
    mutating func copy(_ value: Int) { output = value }

    func finished() {}
}

package enum OrderedCallChecks {
    package static let complete = OrderedCallModel.Machine.ValidationScenario.run("Complete", checking: [])
}
