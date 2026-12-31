import AccessoryPolicy
import Testing

/// The reset policy the accessory example links: a quiet accessory requires power exactly when it is connected.
struct AccessoryResetPolicyTests {
    @Test("A quiet accessory requires power exactly when it is connected")
    func resetPolicy() {
        #expect(ResetPolicy.accepts(connected: false, powered: false))
        #expect(ResetPolicy.accepts(connected: false, powered: true))
        #expect(!ResetPolicy.accepts(connected: true, powered: false))
        #expect(ResetPolicy.accepts(connected: true, powered: true))
    }
}
