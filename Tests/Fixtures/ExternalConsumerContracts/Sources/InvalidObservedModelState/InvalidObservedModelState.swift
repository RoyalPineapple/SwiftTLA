import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct InvalidObservedModelState {
    private(set) var count = 0 {
        didSet {}
    }

    @Action mutating func advance() { count += 1 }
}
