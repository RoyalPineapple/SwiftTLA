import SwiftTLA
import SwiftTLAMacros

/// A checkout that charges a payment processor it does not control. The processor is a protocol the model declares; the app's gateway
/// answers it, and a check tries both answers.
@TLAModel
struct ServicePayment {
    protocol PaymentProcessor: Sendable {
        func charge(_ cents: Int) async -> Receipt
    }

    enum Receipt: Hashable, Sendable, CaseIterable { case approved, declined }

    @Outputs enum Said: Hashable, Sendable { case paid, declined }

    @Service @Fair var payments: any PaymentProcessor
    private(set) var paying = false
    private(set) var paid = false
    private(set) var declined = false

    @Action mutating func pay() throws {
        try #when(!paying)
        paying = true
        paid = false
        declined = false
    }

    @Process private mutating func settle() async throws {
        while true {
            try await started()
            let receipt = await payments.charge(500)
            try await finish(receipt)
        }
    }

    @Step private mutating func started() throws {
        try #when(paying)
    }

    @Step private mutating func finish(_ receipt: Receipt) {
        paying = false
        if receipt == .approved {
            paid = true
            outputs.paid()
        } else {
            declined = true
            outputs.declined()
        }
    }

    @Invariant var oneAnswer: Bool { !(paid && declined) }
    @Reachable var canBePaid: Bool { paid }
    @Reachable var canBeDeclined: Bool { declined }
    @Eventually var answered: Bool { !paying }
}

/// A door lock that locks itself again a while after it opens. The model starts the timer, so the timer is a service
/// call; the app's gateway waits for real time.
@TLAModel
struct ServiceLock {
    protocol Timer: Sendable {
        func wait(seconds: Int) async
    }

    @Service @Fair var timer: any Timer
    private(set) var locked = true

    @Action mutating func unlock() throws {
        try #when(locked)
        locked = false
    }

    @Process private mutating func relock() async throws {
        while true {
            try await opened()
            await timer.wait(seconds: 5)
            try await close()
        }
    }

    @Step private mutating func opened() throws {
        try #when(!locked)
    }

    @Step private mutating func close() {
        locked = true
    }

    @AlwaysEventually var locksAgain: Bool { locked }
}

/// The same lock without `@Fair`: nothing promises that the timer ever fires.
@TLAModel
struct UnpromisedLock {
    protocol Timer: Sendable {
        func wait(seconds: Int) async
    }

    @Service var timer: any Timer
    private(set) var locked = true

    @Action mutating func unlock() throws {
        try #when(locked)
        locked = false
    }

    @Process private mutating func relock() async throws {
        while true {
            try await opened()
            await timer.wait(seconds: 5)
            try await close()
        }
    }

    @Step private mutating func opened() throws {
        try #when(!locked)
    }

    @Step private mutating func close() {
        locked = true
    }

    @AlwaysEventually var locksAgain: Bool { locked }
}

/// A visit to a library whose requests are answered in place: inside the step that asks them, with no `await`. A check
/// tries every reply of each, as it tries every value of a `#oneOf`.
@TLAModel
struct LibraryVisit {
    protocol Library: Sendable {
        func note(visit: Int)
        func isOpen() -> Bool
        func shelf(for genre: Genre) -> Shelf
    }

    enum Genre: Hashable, Sendable, CaseIterable { case poetry, history }
    enum Shelf: Hashable, Sendable, CaseIterable { case top, bottom, missing }

    @Service var library: any Library
    private(set) var visits = 0
    private(set) var found = false
    private(set) var missed = false

    @Action mutating func visit() throws {
        try #when(visits < 2)
        visits += 1
        library.note(visit: visits)
        let open = library.isOpen()
        if open {
            let shelf = library.shelf(for: .poetry)
            found = shelf != .missing
            missed = shelf == .missing
        }
    }

    @Reachable var canFind: Bool { found }
    @Reachable var canMiss: Bool { missed }
    @Invariant var notBoth: Bool { !(found && missed) }
}

/// A request whose argument divides by zero on the second visit: Swift traps there, so a check and TLC must too.
@TLAModel
struct TrappingRequestArgument {
    protocol Logbook: Sendable { func note(share: Int) }
    @Service var logbook: any Logbook
    private(set) var visits = 0
    @Action mutating func visit() throws {
        try #when(visits < 2)
        visits += 1
        logbook.note(share: 10 / (2 - visits))
    }
}

/// A model holding one whose requests are answered in place: the member asks inside the holder's step, and the app's one
/// gateway, passed to the holder, answers.
@TLAModel
struct LibraryBranch {
    @Owned private(set) var visit = LibraryVisit()

    @Action mutating func go() throws {
        try visit.visit()
    }

    @Reachable var canFind: Bool { visit.found }
    @Reachable var canMiss: Bool { visit.missed }
}

/// The same gateway is lent to the sender, the queued receiver and its next turn.
@TLAModel
struct LibraryAnnex {
    @Owned private(set) var reader = LibraryVisit()
    private(set) var pending = false

    @Action mutating func start() throws {
        try reader.visit()
        pending = true
    }

    @Process private mutating func run() async throws {
        while true { try await finish() }
    }

    @Step private mutating func finish() throws {
        try #when(pending)
        try reader.visit()
        pending = false
    }
}

@TLAModel
struct LibraryNetwork {
    @Owned private(set) var local = LibraryVisit()
    @Linked(capacity: 1) var annex = LibraryAnnex()

    @Action mutating func go() throws {
        try local.visit()
        try $annex.send(.start)
    }
}

/// A member whose action returns a value: the number it gives what it admits.
@TLAModel
struct AdmittedCount {
    private(set) var count = 0

    @Action mutating func admit() throws -> Int {
        try #when(count < 2)
        count += 1
        return count
    }
}

/// A holder that keeps the value its member's action returns, in the same step.
@TLAModel
struct AdmittingHolder {
    @Owned private(set) var seen = AdmittedCount()
    private(set) var last = 0

    @Action mutating func step() throws {
        let id = try seen.admit()
        last = id
    }

    @Invariant var follows: Bool { last == seen.count }
    @Reachable var reachesTwo: Bool { last == 2 }
}

/// A reply type whose `allCases` lists only `.yes`, written in an extension in another module (ServiceCallTests.swift),
/// which the gate of this target does not read; in this target the gate would refuse it at the extension. The macro
/// writes out the cases the enum declares, so the check still tries `.no`, and a gateway that answers `.no` takes the
/// model only where a check went.
@TLAModel
struct NarrowedReply {
    protocol Oracle: Sendable {
        func ask() async -> Answer
    }

    enum Answer: Hashable, Sendable, CaseIterable { case yes, no }

    @Service @Fair var oracle: any Oracle
    private(set) var heardNo = false

    @Process private mutating func run() async throws {
        let answer = await oracle.ask()
        try await record(answer)
    }

    @Step private mutating func record(_ answer: Answer) {
        heardNo = answer == .no
    }

    @Reachable var canHearNo: Bool { heardNo }
}

/// A request answered in place inside an `if` arm, followed by another `if` that joins both arms: the export turns the
/// request into a pick, which the arm's join must see (PR 710's review case Q1; TLC reaches 4 states).
@TLAModel
struct ShelfVisit {
    protocol Library: Sendable {
        func shelf() -> Shelf
    }
    enum Shelf: Hashable, Sendable, CaseIterable { case top, missing }
    @Service var library: any Library
    private(set) var visits = 0
    private(set) var found = false
    @Action mutating func visit() throws {
        try #when(visits < 2)
        visits += 1
        if visits > 1 {
            let shelf = library.shelf()
            found = shelf == .top
        }
        if found { visits += 5 }
    }
}
