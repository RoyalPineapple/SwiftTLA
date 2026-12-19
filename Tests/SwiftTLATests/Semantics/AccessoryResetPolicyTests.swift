import AccessoryPolicy
import Testing

/// The reset policy the accessory example links: a quiet accessory requires power exactly when it is connected.
struct AccessoryResetPolicyTests {
    @Test("A quiet accessory requires power exactly when it is connected")
    func resetPolicy() {
        #expect(ResetPolicy.accepts(false, false))
        #expect(ResetPolicy.accepts(false, true))
        #expect(!ResetPolicy.accepts(true, false))
        #expect(ResetPolicy.accepts(true, true))
    }
}
