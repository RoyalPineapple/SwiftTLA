import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct QualifiedStoredFieldBindingModel {
    var value = 2
    var total = 0

    @Action("update")
    mutating func update() {
        let value = 7
        self.value = self.value + 1
        self.total = self.value + (value + self.value)
    }
}
