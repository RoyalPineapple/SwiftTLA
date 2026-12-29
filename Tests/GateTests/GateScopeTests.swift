import SwiftTLAGateCore
import Testing

/// Resolve members and enforce module rules across source files.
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

    @Test func aSiblingFileCannotRedefineTheMeaningOfAppend() {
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
        let result = Gate.check(sources: [("Gap.swift", gap), ("Climber.swift", climber)])
        #expect(result.diagnostics.contains { $0.span.file == "Gap.swift" }, "\(result.diagnostics)")
    }

    @Test func aLateRefusalPreventsPublication() {
        let gap = """
            @TLAModel struct Odd {
                private(set) var n = 0
                @Action mutating func go() throws {
                    n += 1
                    try #when(n < 3)
                }
            }
            """
        let result = Gate.check(sources: [("Gap.swift", gap)])
        #expect(result.diagnostics.contains { $0.span.file == "Gap.swift" && $0.message.contains("before the first assignment") })
        #expect(result.declarations.isEmpty && result.memberRecords.isEmpty && result.bindings.isEmpty)
    }
}
