import SwiftTLAGateCore
import Testing

/// What the gate reads a model's members as, and what it still reads when a target names known gaps.
struct GateScopeTests {
    /// Two files each declare a `fileprivate` model named `Gadget`, as Swift allows. Each holder holds the one of its
    /// own file, so the holder whose `Gadget` can say no after the step writes is refused, whichever file is read first.
    @Test(arguments: [false, true])
    func aPrivateModelIsTheOneOfItsOwnFile(reversed: Bool) {
        let refusing = """
            @TLAModel fileprivate struct Gadget {
                private(set) var n = 0
                @Action mutating func poke() throws {
                    try #when(n < 1)
                    n += 1
                }
            }
            @TLAModel fileprivate struct Holder {
                @Owned private(set) var g = Gadget()
                private(set) var w = 0
                @Action mutating func go() throws {
                    try #when(w < 3)
                    w += 1
                    try g.poke()
                }
            }
            """
        let quiet = """
            @TLAModel fileprivate struct Gadget {
                private(set) var n = 0
                @Action mutating func poke() throws {
                    n += 1
                }
            }
            """
        let files = [("A.swift", refusing), ("B.swift", quiet)]
        let result = Gate.check(sources: reversed ? files.reversed() : files)
        #expect(result.diagnostics.contains { $0.span.file == "A.swift" && $0.message.hasPrefix("This call can say no") },
                "\(result.diagnostics)")
    }

    /// A file whose models a target names as known gaps leaves those models unread, but the rules that read the whole
    /// module still read it: here, an extension that gives a standard word another meaning for every model.
    @Test func aKnownGapFileStillFollowsTheModuleRules() {
        let gap = """
            @TLAModel struct Dummy {
                private(set) var n = 0
            }
            extension Array where Element == Int {
                mutating func append(_ newElement: Int) {}
            }
            """
        let climber = """
            @TLAModel struct Climber {
                private(set) var log: [Int] = []
                @Action mutating func up() throws {
                    try #when(log.count < 2)
                    log.append(1)
                }
            }
            """
        let result = Gate.check(sources: [("Gap.swift", gap), ("Climber.swift", climber)], unread: ["Gap.swift"])
        #expect(result.diagnostics.contains { $0.span.file == "Gap.swift" }, "\(result.diagnostics)")
    }

    /// The models of a known-gap file are not read, so a model there that the gate would refuse is not refused.
    @Test func aKnownGapFileLeavesItsModelsUnread() {
        let gap = """
            @TLAModel struct Odd {
                private(set) var n = 0
                @Action mutating func go() throws {
                    n += 1
                    try #when(n < 3)
                }
            }
            """
        #expect(!Gate.check(sources: [("Gap.swift", gap)]).diagnostics.isEmpty)
        let result = Gate.check(sources: [("Gap.swift", gap)], unread: ["Gap.swift"])
        #expect(result.diagnostics.isEmpty && result.declarations.isEmpty, "\(result.diagnostics)")
    }
}
