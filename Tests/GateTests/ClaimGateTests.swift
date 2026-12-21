import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct ClaimGateTests {
    @Test func eachWitnessGetsItsOwnSearchUnderTheSameStepConstraint() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Models/EdgeBound.swift")
        let result = Gate.check(source: try String(contentsOf: path, encoding: .utf8), file: path.path)
        let model = try #require(result.models.first, "\(result.diagnostics)")
        let module = try model.exported()
        #expect(module.tla.contains("smallStep == count' <= count + 1 /\\ count' <= 2"))
        #expect(module.configuration.contains("ACTION_CONSTRAINT smallStep"))
        #expect(!module.configuration.contains("unreached"))
        #expect(module.reachability.count == 3)
        for name in ["canReachTwo", "canReachFour", "canReachFive"] {
            let search = try #require(module.reachability[name])
            #expect(search.contains("ACTION_CONSTRAINT smallStep"))
            #expect(search.contains("INVARIANT \(name)_unreached"))
            #expect(search.components(separatedBy: "_unreached").count == 2)
        }
    }

    @Test func aConstraintCanOnlyReadTheNextStoredState() throws {
        let source = """
            @TLAModel struct Example {
                private(set) var count = 0
                var double: Int { count * 2 }
                @ActionConstraint func tiny(next: Self) -> Bool { next.double < 3 }
            }
            """
        let error = try #require(Gate.check(source: source, file: "Example.swift").diagnostics.first)
        #expect(error.message == "Read a stored state property through `next`.")
    }
}
