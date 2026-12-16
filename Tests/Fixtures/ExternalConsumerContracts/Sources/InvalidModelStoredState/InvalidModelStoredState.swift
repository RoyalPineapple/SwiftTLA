import SwiftTLA
import SwiftTLAMacros

final class MutableReferenceState {}

@TLAModel
struct InvalidModelStoredState {
    var reference: MutableReferenceState = .init()
    var count = 0

    @Action("step") mutating func step() { count += 1 }
}
