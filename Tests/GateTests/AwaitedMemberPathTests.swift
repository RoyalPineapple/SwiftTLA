import SwiftTLAGateCore
import Testing

/// A process that awaits an owned member's step keeps the one output the step says on each path. A member step whose
/// `if` says nothing and that says its output after the `if` says one output on every path, so the gate accepts it.
struct AwaitedMemberPathTests {
    @Test func anIfThatSaysNothingBeforeTheAnswerIsAccepted() {
        let source = """
            @TLAModel struct Finder {
                @Outputs enum Output: Hashable, Sendable { case done }
                private(set) var y = 0
                @Action mutating func find(x: Bool) {
                    if x { y = 1 }
                    outputs.done()
                }
            }
            @TLAModel struct Asker {
                @Owned private(set) var finder = Finder()
                private(set) var heard = false
                @Process private mutating func ask() async throws {
                    let answer = try await finder.find(x: true)
                    heard = answer == .done
                }
            }
            """
        let result = Gate.check(source: source, file: "Asker.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
    }

    @Test func aPathWithoutTheAnswerIsStillRefused() {
        let source = """
            @TLAModel struct Finder {
                @Outputs enum Output: Hashable, Sendable { case done }
                private(set) var y = 0
                @Action mutating func find(x: Bool) {
                    if x { y = 1; outputs.done() }
                }
            }
            @TLAModel struct Asker {
                @Owned private(set) var finder = Finder()
                private(set) var heard = false
                @Process private mutating func ask() async throws {
                    let answer = try await finder.find(x: true)
                    heard = answer == .done
                }
            }
            """
        let result = Gate.check(source: source, file: "Asker.swift")
        #expect(result.diagnostics.contains { $0.message.contains("can end without saying an output") }, "\(result.diagnostics)")
    }
}
