import SharedPhaseLibrary
import SwiftTLA
import SwiftTLAMacros

@SharedModel
struct PolicyGate {
    private(set) var ready: Bool = #anyOf([false, true])
    private(set) var locked: Bool = #anyOf([false, true])
    private(set) var admitted = false

    @Action mutating func evaluateAdmission() {
        admitted = AdmissionPolicy.permits(ready, locked)
    }
}
