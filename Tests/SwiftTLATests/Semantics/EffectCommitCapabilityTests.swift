import Testing

struct EffectCommitCapabilityTests {
    @Test("Only a published effect batch can deliver and its capability can be consumed once")
    func deliveryRequiresPublicationAndConsumption() throws {
        let baseline = try compile("""
            let delivery = prepared.publish(on: session)
            delivery.deliver(to: ()) {}
            precondition(session.machine == 1)
            """, run: true)
        try #require(baseline.status == 0, "\(baseline.output)")

        let premature = try compile("""
            prepared.deliver(to: ()) {}
            """)
        #expect(premature.status != 0, "\(premature.output)")
        #expect(premature.output.contains("has no member 'deliver'"), "\(premature.output)")

        let repeated = try compile("""
            let delivery = prepared.publish(on: session)
            delivery.deliver(to: ()) {}
            delivery.deliver(to: ()) {}
            """)
        #expect(repeated.status != 0, "\(repeated.output)")
        #expect(repeated.output.contains("delivery") && (repeated.output.contains("consumed more than once")
                || repeated.output.contains("used after consume")), "\(repeated.output)")
    }

    private func compile(_ body: String, run: Bool = false) throws -> (status: Int32, output: String) {
        try runExternalGeneratedConsumer(files: [("EffectCommit.swift", """
            @testable import SwiftTLA

            struct TestEffects: TransitionEffects {
                typealias Receiver = Void
                static func describe(_ row: TransitionEffectObservation) throws -> String { "" }
                static func prepare(_ row: TransitionEffectObservation) throws -> @Sendable (Receiver) -> Void { { _ in } }
            }

            @main struct Client {
                @MainActor static func main() {
                    let session = TransitionEffectSession<Int, Int, TestEffects>.connect(
                        machine: 0, performing: { _, _ in [] }, receiving: { _ in () })
                    precondition(session.machine == 0)
                    let prepared = NativePreparedEffectCommit<Int, TestEffects>(next: 1, requests: [{ _ in }])
                    \(body)
                }
            }
            """)], run: run)
    }
}
