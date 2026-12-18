import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct UnicodeChoice {
    private(set) var candidates: Set<FormalString> = Set<FormalString>(["é", "z"])
    private(set) var selected: FormalString = ""

    @Action("pick") mutating func pick() throws {
        try require(selected == "")
        selected = candidates.first(where: { _ in true })!
    }

    @Invariant("SelectsZ") var selectsZ: Bool { selected == "" || selected == "z" }
}
