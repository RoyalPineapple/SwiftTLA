import SwiftTLA
import SwiftTLAMacros

/// `stay` changes nothing, so its successor keeps every variable.
@TLAModel(named: "GeneratedSkipFrameModel")
struct GeneratedSkipFrameModel {
    private(set) var value: Int = 0

    @Action("stay") mutating func stay() throws {
        try require(true)
    }

    @Invariant("Preserved") var preserved: Bool { value == 0 }
}
