import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SaveBadge {
    var edited: Int = 0  // The revision on screen
    var sent: Int = 0    // The revision we asked to save
    var saved: Int = 0   // The last revision confirmed on disk
    var saving: Bool = false
    var clean: Bool = true

    @Action("edit") mutating func edit() throws {
        try require(edited < 2)
        edited += 1
        clean = false
    }

    @Action("save") mutating func save() throws {
        try require(!saving && !clean)
        sent = edited
        saving = true
    }

    @Action("finished") mutating func finished() throws {
        try require(saving)
        saved = sent
        saving = false
        clean = true  // Bug: which revision finished?
    }

    @Invariant("honestBadge") var honestBadge: Bool {
        !clean || saved == edited
    }
}
