import SwiftTLA
import Testing
import UpstreamParity

struct SymmetryTLCAdmissionTests {
    @Test("TLC symmetry accepts model values and rejects ordinary integer, string and Boolean keys",
          .enabled(if: pinnedTLCIsInstalled), arguments: ["{a, b}", "{1, 2}", #"{"a", "b"}"#, "{FALSE, TRUE}"])
    func checksModelValueRequirement(members: String) throws {
        let source = #"""
        ---- MODULE ExplicitSymmetryControl ----
        EXTENDS TLC
        CONSTANT Members
        VARIABLE x
        Init == x \in Members
        Next == x' \in Members
        Symm == Permutations(Members)
        ====
        """#
        let cfg = """
        INIT Init
        NEXT Next
        CHECK_DEADLOCK FALSE
        CONSTANT Members = \(members)
        SYMMETRY Symm
        """
        let result = try pinnedTLCRun(modules: [("ExplicitSymmetryControl", source)],
            root: "ExplicitSymmetryControl", cfg: cfg, id: "explicit-symmetry-kind")
        if members == "{a, b}" {
            try #require(result.outcome == .completed, "\(result.output)")
            print("Semantic probe · explicit-symmetry-kind · TLC=accepted model values")
        } else {
            try #require(result.outcome != .completed)
            try #require(result.output.contains("Symmetry function must have model values as domain and range"), "\(result.output)")
            print("Semantic probe · explicit-symmetry-kind · TLC=rejected \(members)")
        }
    }
}
