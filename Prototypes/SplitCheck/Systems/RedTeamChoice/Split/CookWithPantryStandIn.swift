// Written by hand by the DESIGN.md rules from Cook in Choice.swift, with Pantry replaced by PantryStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct CookWithPantryStandIn {
    @Linked var pantry = PantryStandIn()
    private(set) var asked = false
    private(set) var answers = 0

    @Action mutating func ask() throws {
        try #when(!asked)
        asked = true
        try $pantry.send(.take)
    }

    @Outputs(of: \Self.$pantry)
    private mutating func pantrySaid(_ output: PantryStandIn.Output) {
        switch output {
        case .fresh: answers = 1
        case .stale: answers = 1
        }
    }
}
