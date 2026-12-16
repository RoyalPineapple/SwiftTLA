import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InvalidObservedModelState {
    var count = 0 {
        didSet {}
    }

    @Action("advance") mutating func advance() { count += 1 }
}
