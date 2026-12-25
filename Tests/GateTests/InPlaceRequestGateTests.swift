import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLAGateCore
import Testing

/// A request answered in place is a requirement without `async` on a `@Service` property's protocol. A step calls it as
/// Swift calls any method, and a check reads the call as a choice of every reply. What cannot check or run that way is
/// refused at the authored line.
@Suite("Requests answered in place")
struct InPlaceRequestGateTests {
    private func messages(_ members: String, fair: Bool = false) -> [String] {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Visit {
                protocol Library: Sendable {
                    func isOpen() -> Bool
                    func shelf() -> Shelf
                    func note(visit: Int)
                    func borrow() throws(LoanError) -> Bool
                    func reserve() async -> Bool
                }
                enum Shelf: Hashable, Sendable, CaseIterable { case top, missing }
                enum LoanError: Error, Hashable, Sendable, CaseIterable { case overdue }
                @Service \(fair ? "@Fair " : "")var library: any Library
                private(set) var visits = 0
                private(set) var found = false
                \(members)
            }
            """
        return Gate.check(source: source, file: "Visit.swift").diagnostics.map(\.message)
    }

    @Test("a reply a check cannot list, with nothing handed to draw it from, is refused")
    func unlisted() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Visit {
                protocol Library: Sendable { func count() -> Int }
                @Service var library: any Library
                private(set) var books = 0
                @Action mutating func visit() throws { books += 1 }
            }
            """
        let found = Gate.check(source: source, file: "Visit.swift").diagnostics.map(\.message)
        #expect(found.contains { $0.hasSuffix("`count` has no such parameter.") }, "\(found)")
    }

    @Test("a reply drawn from the values handed is read as a choice of them, and a fair step may ask it")
    func replyFromArgument() throws {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Turns {
                protocol Order: Sendable { func next(of ready: [Int]) -> Int }
                @Service var order: any Order
                private(set) var last = 0
                @Fair @Action mutating func step() throws {
                    try #when(last < 3)
                    let turn = order.next(of: [1, 2])
                    if turn == 1 && last < 3 { last += turn } else { last += 2 }
                }
            }
            """
        let found = Gate.check(source: source, file: "Turns.swift").diagnostics.map(\.message)
        #expect(found.isEmpty, "\(found)")
    }

    @Test("the library's TurnOrder is read without a declaration in the model, as the library declares it")
    func libraryTurnOrder() throws {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Turns {
                @Service var order: any TurnOrder
                private(set) var last = 0
                @Fair @Action mutating func step() throws {
                    try #when(last < 3)
                    let turn = order.next(of: [1, 2])
                    if turn == 1 && last < 3 { last += turn } else { last += 2 }
                }
            }
            """
        let found = Gate.check(source: source, file: "Turns.swift").diagnostics.map(\.message)
        #expect(found.isEmpty, "\(found)")
        // The gate's copy of the requirement is the library's, word for word.
        let library = try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Sources/SwiftTLA/Runtime/Links/TurnOrder.swift").standardized, encoding: .utf8)
        let declared = try #require(Gate.libraryServices["TurnOrder"]).trimmedDescription
        #expect(library.contains(declared), "\(declared)")
    }

    @Test("a reply drawn from values that can be empty is refused, unless a test before the request says they are not",
          arguments: [
              ("let turn = order.next(of: last == 0 ? [Int]() : [1])", false),
              ("let turn = order.next(of: pool)", false),
              ("try #when(!pool.isEmpty)\n        let turn = order.next(of: pool)", true),
              ("let ready = last == 0 ? [Int]() : [1]\n        try #when(!ready.isEmpty)\n        let turn = order.next(of: ready)", true)
          ])
    func emptyHanded(request: String, accepted: Bool) {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Turns {
                @Service var order: any TurnOrder
                private(set) var pool: [Int] = []
                private(set) var last = 0
                @Action mutating func step() throws {
                    \(request)
                    last = turn
                }
            }
            """
        let found = Gate.check(source: source, file: "Turns.swift").diagnostics.map(\.message)
        if accepted {
            #expect(found.isEmpty, "\(found)")
        } else {
            #expect(found.contains { $0.contains("can be empty, and then it has no reply") }, "\(found)")
        }
    }

    @Test("a protocol of the module named TurnOrder is refused, since a model would take it for the library's")
    func moduleTurnOrder() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            protocol TurnOrder: Sendable { func next(of ready: [Int]) -> Int }

            @TLAModel
            struct Turns {
                @Service var order: any TurnOrder
                private(set) var last = 0
                @Action mutating func step() throws { last = order.next(of: [1]) }
            }
            """
        let found = Gate.check(source: source, file: "Turns.swift").diagnostics.map(\.message)
        #expect(found.contains { $0.contains("is the name of the library's service protocol") }, "\(found)")
    }

    @Test("a model's own protocol named TurnOrder is its own, not the library's")
    func ownTurnOrder() throws {
        let parsed = Parser.parse(source: """
            struct Turns {
                protocol TurnOrder: Sendable { func next(of ready: [Int]) -> Int }
                @Service var order: any TurnOrder
            }
            """)
        let model = try #require(parsed.statements.first?.item.as(StructDeclSyntax.self))
        let property = try #require(Gate.ServiceProperty.all(in: model).first)
        #expect(property.requirement == "TurnOrder")
        let bare = try #require(Parser.parse(source: "struct Turns { @Service var order: any TurnOrder }")
            .statements.first?.item.as(StructDeclSyntax.self))
        let library = try #require(Gate.ServiceProperty.all(in: bare).first)
        #expect(library.requirement == "SwiftTLA.TurnOrder")
    }

    @Test("a reply of a type a check cannot list, with two collections of it, is refused")
    func replyFromTwoArguments() throws {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Turns {
                protocol Order: Sendable { func next(of ready: [Int], or other: Set<Int>) -> Int }
                @Service var order: any Order
                private(set) var last = 0
                @Action mutating func step() throws { last += 1 }
            }
            """
        let found = Gate.check(source: source, file: "Turns.swift").diagnostics.map(\.message)
        #expect(found.contains { $0.hasSuffix("`next` has several; keep one.") }, "\(found)")
    }

    @Test("a step that keeps, tests and makes requests answered in place reads")
    func accepted() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Visit {
                protocol Library: Sendable {
                    func isOpen() -> Bool
                    func shelf() -> Shelf
                    func note(visit: Int)
                }
                enum Shelf: Hashable, Sendable, CaseIterable { case top, missing }
                @Service var library: any Library
                private(set) var visits = 0
                private(set) var found = false
                @Action mutating func visit() throws {
                    try #when(visits < 2)
                    visits += 1
                    library.note(visit: visits)
                    if library.isOpen() {
                        let shelf = library.shelf()
                        found = shelf == .top
                    }
                }
            }
            """
        let result = Gate.check(source: source, file: "Visit.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics.map(\.message))")
        let model = result.models.first { $0.name.swift == "Visit" }
        #expect(model?.dump.contains("= request ") == true, "\(model?.dump ?? "")")
    }

    @Test("a refusal after a request answered in place is refused")
    func refusalAfterRequest() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Visit {
                protocol Library: Sendable { func isOpen() -> Bool }
                @Service var library: any Library
                private(set) var visits = 0
                @Action mutating func visit() throws {
                    let open = library.isOpen()
                    try #when(open)
                    visits += 1
                }
            }
            """
        let found = Gate.check(source: source, file: "Visit.swift").diagnostics.map(\.message)
        #expect(found.contains("This can say no after a request to a service, which the service already answered. Make "
            + "every `try #when` come before the request."), "\(found)")
    }

    @Test("awaiting a request answered in place is refused")
    func awaited() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Visit {
                protocol Library: Sendable { func isOpen() -> Bool }
                @Service var library: any Library
                private(set) var open = false
                @Process private mutating func go() async throws {
                    let now = await library.isOpen()
                    try await record(now)
                }
                @Step private mutating func record(_ now: Bool) { open = now }
            }
            """
        let found = Gate.check(source: source, file: "Visit.swift").diagnostics.map(\.message)
        #expect(found.contains("`isOpen` is answered inside the step that asks it: call it without `await`."), "\(found)")
    }

    @Test("@Fair on a service whose requests are all answered in place is refused")
    func fairInPlace() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Visit {
                protocol Library: Sendable { func isOpen() -> Bool }
                @Service @Fair var library: any Library
                private(set) var visits = 0
                @Action mutating func visit() throws { visits += 1 }
            }
            """
        let found = Gate.check(source: source, file: "Visit.swift").diagnostics.map(\.message)
        #expect(found.contains("`Library` answers every request inside the step that asks it, so every request is "
            + "answered: remove `@Fair`."), "\(found)")
    }

    @Test("a claim that makes a request is refused")
    func claim() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Visit {
                protocol Library: Sendable { func isOpen() -> Bool }
                @Service var library: any Library
                private(set) var visits = 0
                @Action mutating func visit() throws { visits += 1 }
                @Invariant var open: Bool { library.isOpen() }
            }
            """
        let found = Gate.check(source: source, file: "Visit.swift").diagnostics.map(\.message)
        #expect(found.contains("`library` is a service, and a claim is a question about one state: only a step or a "
            + "process sends a service a request."), "\(found)")
    }

    @Test("a request answered in place that can fail is refused for now")
    func throwing() {
        let found = messages("@Action mutating func visit() throws { visits += 1 }")
        #expect(found.contains("A request answered in place can't fail yet. Make the failure a case of the reply's type, "
            + "or make `borrow` `async` and await it in a process."), "\(found)")
    }

    @Test("a model whose services answer some requests in place and await others is refused for now")
    func mixed() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Visit {
                protocol Library: Sendable {
                    func isOpen() -> Bool
                    func reserve() async -> Bool
                }
                @Service var library: any Library
                private(set) var visits = 0
                @Action mutating func visit() throws { visits += 1 }
            }
            """
        let found = Gate.check(source: source, file: "Visit.swift").diagnostics.map(\.message)
        #expect(found.contains("A model's services answer every request inside the step that asks it, or every request "
            + "by `await`, not both yet. `reserve` is `async`; the model's other requests are not."), "\(found)")
    }

    @Test("an action that asks a service and returns a value is refused for now")
    func returning() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Visit {
                protocol Library: Sendable { func isOpen() -> Bool }
                @Service var library: any Library
                private(set) var visits = 0
                @Action mutating func visit() throws -> Bool {
                    let open = library.isOpen()
                    visits += 1
                    return open
                }
            }
            """
        let found = Gate.check(source: source, file: "Visit.swift").diagnostics.map(\.message)
        #expect(found.contains("An action that asks a service returns nothing, for now: keep the reply in the model's "
            + "state, and read it there."), "\(found)")
    }

    @Test("a fair action that asks a service is refused for now")
    func fairAction() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Visit {
                protocol Library: Sendable { func isOpen() -> Bool }
                @Service var library: any Library
                private(set) var visits = 0
                @Fair @Action mutating func visit() throws {
                    if library.isOpen() { visits = 1 }
                }
            }
            """
        let found = Gate.check(source: source, file: "Visit.swift").diagnostics.map(\.message)
        #expect(found.contains("A fair action may not ask a service answered in place, for now: the check would assume "
            + "the service eventually gives the reply the claim needs. Remove `@Fair`."), "\(found)")
    }

    @Test("a holder's refusal after a member call that asks a service is refused")
    func refusalAfterMemberRequest() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Visit {
                protocol Library: Sendable { func isOpen() -> Bool }
                @Service var library: any Library
                private(set) var open = false
                @Action mutating func visit() throws { if library.isOpen() { open = true } }
            }

            @TLAModel
            struct Branch {
                @Owned private(set) var visit = Visit()
                private(set) var tries = 0
                @Action mutating func go() throws {
                    try visit.visit()
                    try #when(tries < 2)
                    tries += 1
                }
            }
            """
        let found = Gate.check(source: source, file: "Branch.swift").diagnostics.map(\.message)
        // The member's write and its request both come before the holder's refusal: either rule refuses it.
        #expect(found.contains { $0.hasPrefix("This can say no after a request to a service")
            || $0.hasPrefix("`try #when` comes before the first assignment") }, "\(found)")
    }

    @Test("a holder's fair action that calls a member that asks a service is refused")
    func fairHolder() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Visit {
                protocol Library: Sendable { func isOpen() -> Bool }
                @Service var library: any Library
                private(set) var open = false
                @Action mutating func visit() throws { if library.isOpen() { open = true } }
            }

            @TLAModel
            struct Branch {
                @Owned private(set) var visit = Visit()
                @Fair @Action mutating func go() throws { try visit.visit() }
            }
            """
        let found = Gate.check(source: source, file: "Branch.swift").diagnostics.map(\.message)
        #expect(found.contains { $0.hasPrefix("A fair action may not ask a service answered in place") }, "\(found)")
    }

    @Test("a request answered in place takes values: inout and function parameters are refused")
    func valueParameters() {
        for parameter in ["_ balance: inout Int", "_ settle: @Sendable () -> Void"] {
            let source = """
                import SwiftTLA
                import SwiftTLAMacros

                @TLAModel
                struct Bank {
                    protocol Ledger: Sendable { func record(\(parameter)) }
                    @Service var ledger: any Ledger
                    private(set) var balance = 0
                    @Action mutating func pay() throws { balance += 1 }
                }
                """
            let found = Gate.check(source: source, file: "Bank.swift").diagnostics.map(\.message)
            #expect(found.contains { $0.hasPrefix("A request answered in place takes values") }, "\(parameter): \(found)")
        }
    }

    @Test("a request's arguments are read as values of the model")
    func arguments() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Bank {
                protocol Ledger: Sendable { func record(_ amount: Int) -> Bool }
                @Service var ledger: any Ledger
                private(set) var balance = 0
                @Action mutating func pay() throws {
                    balance += 1
                    if ledger.record(undeclared) { balance = 0 }
                }
            }
            """
        let found = Gate.check(source: source, file: "Bank.swift").diagnostics
        #expect(!found.isEmpty)
    }

    @Test("a request's `.name` argument is read against its parameter's type: a static outside the model is refused")
    func implicitMemberArgument() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            struct Clock { static var now: Int { 3 } }

            @TLAModel
            struct Bank {
                protocol Ledger: Sendable { func record(_ at: Int) -> Bool }
                @Service var ledger: any Ledger
                private(set) var balance = 0
                @Action mutating func pay() throws {
                    if ledger.record(.now) { balance = 1 }
                }
            }
            """
        let found = Gate.check(source: source, file: "Bank.swift").diagnostics
        #expect(!found.isEmpty)
    }

    @Test("a holder keeps the value its owned member's action returns, in the same step")
    func memberValue() {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @TLAModel
            struct Seen {
                private(set) var count = 0
                @Action mutating func admit() throws -> Int {
                    try #when(count < 2)
                    count += 1
                    return count
                }
            }

            @TLAModel
            struct Explore {
                @Owned private(set) var seen = Seen()
                private(set) var last = 0
                @Action mutating func step() throws {
                    let id = try seen.admit()
                    last = id
                }
                @Invariant var follows: Bool { last == seen.count }
            }
            """
        let result = Gate.check(source: source, file: "Explore.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics.map(\.message))")
    }
}
