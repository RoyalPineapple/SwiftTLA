import SharedPhaseLibrary
import SwiftTLA
import SwiftTLAMacros

@SharedModel
struct PolicyGate {
    var ready: Bool = oneOf([false, true])
    var locked: Bool = oneOf([false, true])
    var admitted = false

    @Action("evaluateAdmission") mutating func evaluateAdmission() {
        admitted = AdmissionPolicy.permits(ready, locked)
    }
}
