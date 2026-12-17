import SwiftTLA
import SwiftTLAMacros

private enum ActionFairness {
    static let weak: SwiftTLA.ActionFairness = .strong
}

@TLAModel
struct TogglingFairnessModel {
    var ready: Bool = false
    var fired: Bool = false
    var waited: Bool = false

    @Action("toggle")
    mutating func toggle() { ready = !ready }

    @Action("fire", fairness: SwiftTLA.ActionFairness.strong)
    mutating func fire() throws {
        try SwiftTLA.require(ready)
        fired = true
    }

    @Action("wait", fairness: SwiftTLA.ActionFairness.weak)
    mutating func wait() throws {
        try SwiftTLA.require(!ready)
        waited = true
    }
}
