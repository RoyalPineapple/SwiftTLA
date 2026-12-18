import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ActionDeclarationBindingModel {
    private(set) var value = 0

    @Action mutating func putFirst() { value = 1 }
    @Fair @Action mutating func putSecond() { value = 2 }
    @Action mutating func reset() { value = 0 }
}
