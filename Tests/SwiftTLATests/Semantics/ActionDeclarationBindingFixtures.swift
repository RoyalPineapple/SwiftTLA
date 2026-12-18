import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ActionDeclarationBindingModel {
    private(set) var value = 0

    @Action("putFirst") mutating func putFirst() { value = 1 }
    @Fair @Action("putSecond") mutating func putSecond() { value = 2 }
    @Action("reset") mutating func reset() { value = 0 }
}
