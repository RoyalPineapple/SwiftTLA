import SwiftTLAGateCore
import Testing

/// Removing or replacing a copy retires its outstanding calls and starts the next copy fresh. The gate refuses the
/// owned copy writes for which it cannot show that.
struct CopyReplacementRefusalTests {
    /// The action's body starts on line 10 of the source.
    private static func diagnostics(_ action: String, process: Bool = true) -> [Diagnostic] {
        let work = process
            ? "    @Process private static func run() async throws { try await start() }\n    @Step private mutating func start()"
            : "\n    @Action mutating func start()"
        let source = """
            @TLAModel struct Worker {
                private(set) var jobs = 0
            \(work) { jobs += 1 }
            }
            @TLAModel struct Owner {
                @Owned private(set) var workers: [MemberID<Worker>: Worker] = [:]
                private(set) var open = true
            \(action)
            }
            """
        return Gate.check(source: source, file: "Owner.swift", copies: ["workers": 1]).diagnostics
    }

    private static func hire(_ body: String) -> String {
        "    @Action mutating func hire(_ id: MemberID<Worker>) throws {\n        \(body)\n    }"
    }

    private static let free = "Make a copy with a process or linked calls only under a free id: a live copy would keep both. " +
        "Require it on this path first: `try #when(workers[id] == nil)`."
    private static let sameStep = "Removing `workers[id]` and making it again in one step would hand the removed copy's " +
        "process and calls to the new one. Make the new copy in a later step."

    @Test("A new copy needs its id to be free on the same path", arguments: [
        "try #when(workers[id] == nil)\n        workers[id] = Worker()",
        "try #when(open && workers[id] == nil)\n        workers[id] = Worker()",
        "try #when((workers[id] == nil) && open)\n        workers[id] = Worker()",
        "if workers[id] == nil {\n            workers[id] = Worker()\n        }"
    ])
    func freeIdAccepted(_ body: String) {
        let found = Self.diagnostics(Self.hire(body))
        #expect(found.isEmpty, "\(found)")
    }

    @Test("A copy written under an id that may be live is refused where it is written", arguments: [
        ("workers[id] = Worker()", 10),
        ("if open {\n            workers[id] = Worker()\n        }", 11),
        ("try #when(workers[id] != nil)\n        workers[id] = Worker()", 11),
        ("if workers[id] == nil {\n            open = false\n        }\n        workers[id] = Worker()", 13)
    ])
    func liveIdRefused(_ body: String, line: Int) {
        let found = Self.diagnostics(Self.hire(body))
        #expect(found.map(\.message) == [Self.free], "\(found)")
        #expect(found.first?.line == line)
    }

    @Test("A copy with no process or linked calls has nothing to carry over")
    func plainCopyAccepted() {
        let found = Self.diagnostics(Self.hire("workers[id] = Worker()"), process: false)
        #expect(found.isEmpty, "\(found)")
    }

    @Test("Removing a copy and making it again on one path is refused")
    func sameStepReplacementRefused() {
        let found = Self.diagnostics(Self.hire("try #when(workers[id] != nil)\n        workers[id] = nil\n        workers[id] = Worker()"))
        #expect(found.map(\.message) == [Self.sameStep], "\(found)")
        #expect(found.first?.line == 12)
    }
}
