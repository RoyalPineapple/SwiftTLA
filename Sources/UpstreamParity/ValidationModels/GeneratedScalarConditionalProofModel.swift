import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct GeneratedScalarConditionalProofModel {
    private(set) package var left: Int = anyOf(Set([2, 4]))
    private(set) package var right = 3
    private(set) package var selected = false

    @Action("choose") mutating func choose() {
        if left < right {
            selected = true
        } else {
            selected = false
        }
    }
}
