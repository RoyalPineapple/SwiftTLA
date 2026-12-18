import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InvalidObservedModelState {
    private(set) var count = 0 {
        didSet {}
    }

    @Action("advance") mutating func advance() { count += 1 }
}
