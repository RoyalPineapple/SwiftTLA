import SwiftTLA
import SwiftTLAMacros

/// `stay` changes nothing, so its successor keeps every variable.
@TLAModel(named: "GeneratedSkipFrameModel")
struct GeneratedSkipFrameModel {
    private(set) var value: Int = 0

    @Action mutating func stay() throws {
        try require(true)
    }

    @TLAName("Preserved") @Invariant var preserved: Bool { value == 0 }
}
