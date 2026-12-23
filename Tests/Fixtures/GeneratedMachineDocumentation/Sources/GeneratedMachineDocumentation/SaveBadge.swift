import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct SaveBadge {
    private(set) var edited: Int = 0  // The revision on screen
    private(set) var sent: Int = 0    // The revision we asked to save
    private(set) var saved: Int = 0   // The last revision confirmed on disk
    private(set) var saving: Bool = false
    private(set) var clean: Bool = true

    @Action mutating func edit() throws {
        try #when(edited < 2, "Two edits is enough for the check")
        edited += 1
        clean = false
    }

    @Action mutating func save() throws {
        try #when(!saving && !clean, "Nothing new to save")
        sent = edited
        saving = true
    }

    @Action mutating func finished() throws {
        try #when(saving, "No save is running")
        saved = sent
        saving = false
        clean = true  // Bug: which revision finished?
    }

    @Invariant var honestBadge: Bool {
        !clean || saved == edited
    }
}
