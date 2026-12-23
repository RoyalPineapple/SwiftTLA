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
                protocol Bank: Sendable {
                    func charge(_ cents: Int) async -> Charge
                    func rate() async -> Int
                    func fails() async throws -> Bool
                }
                enum Charge: Hashable, Sendable, CaseIterable { case approved, declined }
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
            @Service var bank: any Bank
            @Process private mutating func settle() async throws {
                let charge = await bank.charge(500)
                try await finish(charge)
            }
            @Step private mutating func finish(_ charge: Charge) { paid = charge == .approved }
            """) == [])
    }

    @Test("a service call whose reply a check can't try in full is refused")
    func endlessAnswer() {
        let found = messages("""
            @Service var bank: any Bank
            @Process private mutating func settle() async throws {
                let rate = await bank.rate()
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
            @Service var bank: any Bank
            @Invariant var known: Bool { paid || bank.isKnown }
            """)
        #expect(found.contains("`bank` is a service: only a process sends it a request, with `await bank.call(...)`."), "\(found)")
    }

    @Test("a service property with a value is refused")
    func withValue() {
        let found = messages("@Service var bank: any Bank = Never.self as! any Bank")
        #expect(found.contains { $0.hasPrefix("Write a @Service property as `@Service var name: any Protocol`") }, "\(found)")
    }

    @Test("a model that holds members and makes service calls is refused")
    func holdsMembers() {
        let found = messages("""
            @Service var bank: any Bank
            @Process private mutating func settle() async throws {
                let charge = await bank.charge(500)
                try await finish(charge)
            }
            @Step private mutating func finish(_ charge: Charge) { paid = charge == .approved }
            """, holding: "@Owned private var light = Light()")
        #expect(found.contains("A model that holds members can't make service calls yet. Make the service call in a model "
            + "that holds no members and runs on its own actor."), "\(found)")
    }
}
