import AccessoryPolicy
import Foundation
import SwiftTLA

/// The app's hub and accessory: the machine of `AccessoryResetPair`. Each button sends one input; what the hub and
/// the accessory say to each other happens inside the same step. The checking is in `AccessoryResetPairTests`.
struct AccessoryResetDemo {
    typealias Machine = _CheckedSubject<AccessoryResetPair>

    private(set) var machine: Machine

    init() throws {
        machine = try Machine(configuredWith: .init())
    }

    /// The hub and the accessory as the author's struct. No output leaves the model (its methods take them all), so no
    /// `connect` handler would ever receive a state: the demo reads the machine after each send.
    var pair: AccessoryResetPair {
        get throws { try machine._systemModel() }
    }

    /// Whether the shared policy accepts the current state. The model's claims call the same function.
    var policyAccepts: Bool {
        get throws {
            let pair = try pair
            return ResetPolicy.accepts(pair.accessory.connected, pair.hub.powered)
        }
    }

    func canSend(_ action: Machine.Action) -> Bool {
        (try? machine.isEnabled(action)) == true
    }

    mutating func send(_ action: Machine.Action) throws {
        try machine.send(action)
    }
}
