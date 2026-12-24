// Written by hand by the DESIGN.md rules from Room in ProcessBranch.swift, with Lamp replaced by LampStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct RoomWithLampStandIn {
    @Linked var lamp = LampStandIn()
    private(set) var sawLight = false

    @Outputs(of: \Self.$lamp)
    private mutating func lampSaid(_ output: LampStandIn.Output) {
        switch output {
        case .lit: sawLight = true
        case .dark: break
        }
    }

    @Invariant var neverLit: Bool { !sawLight }
}
