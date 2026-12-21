import SwiftTLA
import SwiftTLAMacros

/// `Init` occupies a formal behavior name, so its formal name is renamed while its Swift name stays.
@TLAName("BoundStateNames") @TLAModel
struct BoundStateNamesModel {
    @TLAName(label: "Current text") private(set) var text: String = "payload"
    @TLAName(label: "Current text") private(set) var Init: Int = #anyOf(0...1)
    @TLAName(label: "Visited?") private(set) var seen = false

    @Action mutating func visit() throws {
        try #when(!seen)
        Init += 1
        text = "visited"
        seen = true
    }
}

/// Every declared name is a Swift keyword written with backticks.
@TLAName("EscapedStateNames") @TLAModel
struct EscapedStateNamesModel {
    let `switch`: Int

    private(set) var `repeat`: String = "payload"
    private(set) var `default`: Int
    private(set) var `case` = false

    init(`switch`: Int) {
        self.`switch` = `switch`
        `default` = `switch`
    }

    @Action mutating func visit() throws {
        try #when(!`case`)
        `default` += 1
        `repeat` = "visited"
        `case` = true
    }

    @Invariant var `defer`: Bool { `default` <= 2 }
}

extension EscapedStateNamesModel {
    static func scenarios() throws -> [CheckRequest<Machine>] {
        [.init("one", label: "One", configuration: .init(switch: 1), checking: [.`defer`])]
    }
}
