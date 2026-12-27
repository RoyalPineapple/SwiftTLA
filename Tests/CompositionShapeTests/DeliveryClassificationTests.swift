import SwiftTLA
import Testing

struct DeliveryClassificationTests {
    @Test func aServiceOutputIsNotAnotherRequest() {
        // This holder has both an owned process and a linked service.
        #expect(T_O1_PNS._isRequest(._action(.ring)))
        #expect(!T_O1_PNS._isRequest(.svc(.pong)))
    }
}
