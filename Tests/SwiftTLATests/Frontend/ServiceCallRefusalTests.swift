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
                    func tries() async throws(PaymentError) -> Receipt
                    func loose() async throws(Int) -> Receipt
                }
                enum Receipt: Hashable, Sendable, CaseIterable { case approved, declined }
                enum PaymentError: Error, Hashable, Sendable, CaseIterable { case declined, timedOut }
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

    @Test("a request that can fail, caught in a do/catch that reads the error, is accepted")
    func caughtAccepted() {
        #expect(messages("""
            @Service var payments: any PaymentProcessor
            @Process private mutating func settle() async throws {
                let receipt: Receipt
                do {
                    receipt = try await payments.tries()
                } catch let failure {
                    try await failed(failure)
                    return
                }
                try await finish(receipt)
            }
            @Step private mutating func finish(_ receipt: Receipt) { paid = receipt == .approved }
            @Step private mutating func failed(_ failure: PaymentError) { paid = failure == .timedOut }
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
        #expect(found.contains("`payments` is a service, and a claim is a question about one state: only a step or a process "
            + "sends a service a request."), "\(found)")
    }

    @Test("a service property with a value is refused")
    func withValue() {
        let found = messages("@Service var payments: any PaymentProcessor = Never.self as! any PaymentProcessor")
        #expect(found.contains { $0.hasPrefix("Write a @Service property as `@Service var name: any Protocol`") }, "\(found)")
    }

    @Test("a model that holds members and awaits a service is refused")
    func holdsMembers() {
        let found = messages("""
            @Service var payments: any PaymentProcessor
            @Process private mutating func settle() async throws {
                let receipt = await payments.charge(500)
                try await finish(receipt)
            }
            @Step private mutating func finish(_ receipt: Receipt) { paid = receipt == .approved }
            """, holding: "@Owned private(set) var light = Light()")
        #expect(found.contains("A model that holds members can't await a service yet. Answer its requests inside the "
            + "step (a requirement without `async`), or await it in a model that holds no members."), "\(found)")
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
            + "with an error enum the model declares, or make the failure a case of the reply's type."), "\(found)")
    }

    @Test("a typed error the model does not declare as a finite enum is refused")
    func errorNotFinite() {
        let found = messages("""
            @Service var payments: any PaymentProcessor
            @Process private mutating func settle() async throws {
                let receipt: Receipt
                do {
                    receipt = try await payments.loose()
                } catch {
                    try await finish(.declined)
                    return
                }
                try await finish(receipt)
            }
            @Step private mutating func finish(_ receipt: Receipt) { paid = receipt == .approved }
            """)
        #expect(found.contains("A service throws an error enum the model declares, `CaseIterable` and `Error`, so a check "
            + "can try every failure. `Int` is not one."), "\(found)")
    }

    @Test("a request that can fail outside a do is refused: an error that leaves a process is not checked yet")
    func uncaught() {
        let found = messages("""
            @Service var payments: any PaymentProcessor
            @Process private mutating func settle() async throws {
                let receipt = try await payments.tries()
                try await finish(receipt)
            }
            @Step private mutating func finish(_ receipt: Receipt) { paid = receipt == .approved }
            """)
        #expect(found.contains("`tries` can fail with `PaymentError`. Send the request as the first line of a `do`, and "
            + "catch the error: a process that lets the error escape is not checked yet."), "\(found)")
    }

    @Test("a do/catch with patterns is refused, with one catch suggested")
    func catchPatterns() {
        let found = messages("""
            @Service var payments: any PaymentProcessor
            @Process private mutating func settle() async throws {
                let receipt: Receipt
                do {
                    receipt = try await payments.tries()
                } catch .declined {
                    try await finish(.declined)
                } catch {
                    try await finish(.declined)
                }
            }
            @Step private mutating func finish(_ receipt: Receipt) { paid = receipt == .approved }
            """)
        #expect(found.contains("Catch the error with one `catch`, and pass `error` to a step that switches on it."), "\(found)")
    }

    @Test("a statement after the request in a do is refused: Swift's catch would catch what it throws too")
    func statementAfterRequest() {
        let found = messages("""
            @Service var payments: any PaymentProcessor
            @Process private mutating func settle() async throws {
                let receipt: Receipt
                do {
                    receipt = try await payments.tries()
                    try #when(!paid)
                } catch {
                    try await finish(.declined)
                    return
                }
                try await finish(receipt)
            }
            @Step private mutating func finish(_ receipt: Receipt) { paid = receipt == .approved }
            """)
        #expect(found.contains("Put this after the `do`: the `do` holds only the request to the service, so the `catch` "
            + "catches only the service's error."), "\(found)")
    }

    @Test("a request whose reply is thrown away in a do is refused at the request")
    func discardedReply() {
        let found = messages("""
            @Service var payments: any PaymentProcessor
            @Process private mutating func settle() async throws {
                do {
                    try await payments.tries()
                } catch {
                    try await finish(.declined)
                }
            }
            @Step private mutating func finish(_ receipt: Receipt) { paid = receipt == .approved }
            """)
        #expect(found.contains("Keep the service's reply: declare `let reply: Reply` before the `do`, and write "
            + "`reply = try await ...` in it."), "\(found)")
    }

    @Test("a do/catch whose first line is not a request to a service is refused")
    func doWithoutRequest() {
        let found = messages("""
            @Service var payments: any PaymentProcessor
            @Process private mutating func settle() async throws {
                do {
                    try await finish(.approved)
                    let receipt = try await payments.tries()
                    try await finish(receipt)
                } catch {
                    try await finish(.declined)
                }
            }
            @Step private mutating func finish(_ receipt: Receipt) { paid = receipt == .approved }
            """)
        #expect(found.contains("A `do` in a process holds one request to a service that throws a typed error: `try await "
            + "service.request()`, or `reply = try await service.request()` for a `let reply: Reply` declared before the `do`."),
            "\(found)")
    }
}
