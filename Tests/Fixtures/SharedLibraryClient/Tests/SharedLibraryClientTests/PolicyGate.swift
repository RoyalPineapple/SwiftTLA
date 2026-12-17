import SharedPhaseLibrary
import SwiftTLA
import SwiftTLAMacros

@SharedModel
struct PolicyGate {
    var ready: Bool = anyOf([false, true])
    var locked: Bool = anyOf([false, true])
    var admitted = false

    @Action("evaluateAdmission") mutating func evaluateAdmission() {
        admitted = AdmissionPolicy.permits(ready, locked)
    }
}
