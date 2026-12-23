import SwiftTLA
import SwiftTLAMacros
#if canImport(SwiftUI)
import SwiftUI

struct LinkedStatusView: View {
    @Binding var answered: Bool
    var body: some View { Toggle("Answered", isOn: $answered) }
}
#endif

@TLAModel
struct ChimeClient {
    @Linked var service: FiniteChime
    private(set) var rang = false

    @Action mutating func ring() throws {
        try #when(!rang)
        rang = true
        try $service.send(.ring)
    }
}

@TLAModel
struct ChimeShop {
    @Linked var supplied: FiniteChime
    @Owned private(set) var client = ChimeClient(service: \Self.$supplied)

    @Action mutating func ring() throws { try client.ring() }
}

@TLAModel
struct ChimeOwner {
    @Linked(capacity: 2) var chime = FiniteChime()
    @Owned private(set) var left = ChimeClient(service: \Self.$chime)
    @Owned private(set) var right = ChimeShop(supplied: \Self.$chime)
    private(set) var confirmed = 0

    @Action mutating func ringLeft() throws { try left.ring() }
    @Action mutating func ringRight() throws { try right.ring() }

    @Outputs(of: \Self.$chime)
    private mutating func receive(_ reply: FiniteChime.Output) {
        switch reply {
        case .counted(let value): confirmed = value
        }
    }

    @Reachable var both: Bool { confirmed == 2 }
}
