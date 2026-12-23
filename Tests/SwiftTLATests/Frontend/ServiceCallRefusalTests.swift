import SwiftTLAGateCore
import Testing

/// A service call that compiles must check, run and export. What the first version does not support is refused at the
/// authored line, never left to fail later.
@Suite("A service call the first version can't run is refused where it is written")
struct ServiceCallRefusalTests {
    private func messages(_ members: String, holding: String = "") -> [String] {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Light {
                private(set) var on = false
                @Action mutating func flip() throws { on = !on }
            }

            @TLAModel
            struct Pay {
                protocol PaymentProcessor: Sendable {
                    func charge(_ cents: Int) async -> Receipt
                    func rate() async -> Int
                    func fails() async throws -> Bool
                }
                enum Receipt: Hashable, Sendable, CaseIterable { case approved, declined }
                \(holding)
                private(set) var paid = false
                @Action mutating func pay() throws { try #when(!paid) }
                \(members)
            }
            """
        return Gate.check(source: source, file: "Pay.swift").diagnostics.map(\.message)
    }

    @Test("the model in the tests is accepted")
    func accepted() {
        #expect(messages("""
            @Service var payments: any PaymentProcessor
            @Process private mutating func settle() async throws {
                let receipt = await payments.charge(500)
                try await finish(receipt)
            }
            @Step private mutating func finish(_ receipt: Receipt) { paid = receipt == .approved }
            """) == [])
    }

    @Test("a service call whose reply a check can't try in full is refused")
    func endlessAnswer() {
        let found = messages("""
            @Service var payments: any PaymentProcessor
            @Process private mutating func settle() async throws {
                let rate = await payments.rate()
                try await finish(rate)
            }
            @Step private mutating func finish(_ rate: Int) { paid = rate > 0 }
            """)
        #expect(found.contains("A service replies with `Bool`, nothing, or a `CaseIterable` enum the model declares, "
            + "so a check can try every reply. `Int` is none of these."), "\(found)")
    }

    @Test("a service property read outside a process is refused")
    func readOutsideProcess() {
        let found = messages("""
            @Service var payments: any PaymentProcessor
            @Invariant var known: Bool { paid || payments.isKnown }
            """)
        #expect(found.contains("`payments` is a service: only a process sends it a request, with `await payments.call(...)`."), "\(found)")
    }

    @Test("a service property with a value is refused")
    func withValue() {
        let found = messages("@Service var payments: any PaymentProcessor = Never.self as! any PaymentProcessor")
        #expect(found.contains { $0.hasPrefix("Write a @Service property as `@Service var name: any Protocol`") }, "\(found)")
    }

    @Test("a model that holds members and makes service calls is refused")
    func holdsMembers() {
        let found = messages("""
            @Service var payments: any PaymentProcessor
            @Process private mutating func settle() async throws {
                let receipt = await payments.charge(500)
                try await finish(receipt)
            }
            @Step private mutating func finish(_ receipt: Receipt) { paid = receipt == .approved }
            """, holding: "@Owned private(set) var light = Light()")
        #expect(found.contains("A model that holds members can't make service calls yet. Make the service call in a model "
            + "that holds no members and runs on its own actor."), "\(found)")
    }

    @Test("a service method that throws an untyped error is refused, with typed throws suggested")
    func untypedThrows() {
        let found = messages("""
            @Service var payments: any PaymentProcessor
            @Process private mutating func settle() async throws {
                let failed = await payments.fails()
                try await finish(failed)
            }
            @Step private mutating func finish(_ failed: Bool) { paid = !failed }
            """)
        #expect(found.contains("`fails` throws any error, so a check can't try every failure. Write `throws(SomeError)` "
            + "with an error type a check can list, or make the failure a case of the reply's type."), "\(found)")
    }
}
