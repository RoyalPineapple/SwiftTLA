import Foundation
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    /// A linked member is busy while one of its owned members can take a turn, and a message waits for it then: it is
    /// not refused. `Top` sends `ring`, then `after`; `Holder` rings its owned `Worker`, whose `finish` makes `Holder`
    /// hear. `after` waits for what `finish` does, so `NoUnacceptedMessage` holds; when `after` would refuse once
    /// `finish` has run, or always, the claim fails.
    @Test(arguments: [("heard", true), ("!heard", false), ("second", false)])
    func aBusyMemberHoldsAMessageBack(_ condition: String, accepted: Bool) throws {
        let source = """
            import SwiftTLA
            import SwiftTLAMacros

            @Fair @TLAModel
            struct Worker {
                @Outputs enum Output: Hashable, Sendable { case done }
                private(set) var rung = false
                @Action mutating func ring() {
                    rung = true
                }
                @Process private static func run() async throws {
                    try await finish()
                }
                @Step private mutating func finish() throws {
                    try #when(rung)
                    outputs.done()
                }
            }

            @TLAModel
            struct Holder {
                @Outputs enum Output: Hashable, Sendable { case heard }
                @Owned private(set) var m = Worker()
                private(set) var heard = false
                private(set) var second = false
                @Action mutating func ring() {
                    m.ring()
                }
                @Action mutating func after() throws {
                    try #when(\(condition))
                    second = true
                }
                @Outputs(of: \\Self.m)
                private mutating func memberSaid(_ output: Worker.Output) {
                    switch output {
                    case .done: heard = true
                    }
                }
            }

            @TLAModel
            struct Top {
                @Linked var p = Holder()
                private(set) var sent = 0
                @Fair @Action mutating func ring() throws {
                    try #when(sent == 0)
                    try $p.send(.ring)
                    sent = 1
                }
                @Fair @Action mutating func after() throws {
                    try #when(sent == 1)
                    try $p.send(.after)
                    sent = 2
                }
                @Outputs(of: \\Self.$p)
                private mutating func parentSaid(_ output: Holder.Output) {
                    switch output {
                    case .heard: break
                    }
                }
            }
            """
        let result = Gate.check(source: source, file: "BusyMember.swift")
        let model = try #require(result.models.first { $0.name.swift == "Top" }, "\(result.diagnostics)")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, stdout, _) = try runTLC(model, in: directory)
        let refused = stdout.contains("Invariant NoUnacceptedMessage is violated")
        #expect(refused != accepted, "\(condition): \(stdout)")
        if accepted { #expect(status == 0, "\(stdout)") }
    }
}
