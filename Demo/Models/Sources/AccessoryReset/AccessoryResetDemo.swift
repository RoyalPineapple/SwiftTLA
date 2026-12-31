import AccessoryPolicy

extension AccessoryResetPair {
    /// The app also shows the policy while a link request is waiting for power.
    var policyAccepts: Bool {
        ResetPolicy.accepts(connected: accessory.connected, powered: hub.powered)
    }
}
