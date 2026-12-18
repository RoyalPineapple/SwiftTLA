import SwiftTLA
import SwiftTLAMacros

final class MutableReferenceState {}

@TLAModel
struct InvalidModelStoredState {
    private(set) var reference: MutableReferenceState = .init()
    private(set) var count = 0

    @Action("step") mutating func step() { count += 1 }
}
