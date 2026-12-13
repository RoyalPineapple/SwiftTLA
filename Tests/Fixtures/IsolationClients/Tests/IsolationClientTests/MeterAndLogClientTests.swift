import IsolationClient
import Testing

struct MeterAndLogClientTests {
    @Test
    @MainActor
    func connectedDeliveryKeepsOrderAndAcceptsAnExternalReading() throws {
        let readings = try recordMeterReadings()

        #expect(readings.delivered.previous == 11)
        #expect(readings.delivered.last == 12)
        #expect(readings.external.previous == 12)
        #expect(readings.external.last == 5)
    }
}
