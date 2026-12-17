import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct GeneratedScalarConditionalProofModel {
    package var left: Int = anyOf(Set([2, 4]))
    package var right = 3
    package var selected = false

    @Action("choose") mutating func choose() {
        if left < right {
            selected = true
        } else {
            selected = false
        }
    }
}
