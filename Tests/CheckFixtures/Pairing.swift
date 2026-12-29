import SwiftTLA
import SwiftTLAMacros

/// The phone, device and server of the wiring proposal, as three members and their `@Outputs` methods.
/// `PairingByHand` writes the same system by hand as one model, so the two must reach the same states.
///
/// The three models are ordinary models declared in another file. The model names each one by its type. Its inputs
/// are the two actions `PairingByHand` takes from outside: the phone's `tapPair` and the server's `block`. Every output
/// reaches another member, so nothing leaves the model.
@TLAModel
struct Pairing {
    @Owned private(set) var phone = Phone()
    @Owned private(set) var device = Device()
    @Owned private(set) var server = Server()

    @Action mutating func tapPair() throws {
        // Refuse before the first event. The synchronous deliveries below must then succeed.
        try #when(device.state == .free)
        try phone.tapPair()
    }

    @Action mutating func block() {
        server.block()
    }

    @Outputs(of: \Self.phone)
    private mutating func phoneSaid(_ output: Phone.Output) throws {
        switch output {
        case .pairRequest: try device.pairRequested()
        }
    }

    @Outputs(of: \Self.device)
    private mutating func deviceSaid(_ output: Device.Output) throws {
        switch output {
        case .check: try server.check()
        case .accepted: try phone.paired()
        case .refused: try phone.rejected()
        }
    }

    @Outputs(of: \Self.server)
    private mutating func serverSaid(_ output: Server.Output) throws {
        switch output {
        case .allowed: try device.allowed()
        case .denied: try device.denied()
        }
    }

    @Invariant var pairedMeansBound: Bool { phone.state != .paired || device.state == .bound }

    @Temporal var requestIsAnswered: TemporalProperty { .leadsTo(phone.state == .waiting, phone.state != .waiting) }
}
