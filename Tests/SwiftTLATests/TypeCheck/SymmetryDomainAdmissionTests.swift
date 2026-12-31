@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing

struct SymmetryDomainAdmissionTests {
    @Test("Independent permutation groups reject a member shared by both parameters")
    func independentDomainsCannotOverlap() {
        let spec = TLASpec("OverlappingGroups") { scope in
            let nodes = scope.parameter(as: Set<Int>.self,
                in: NonEmptySubsets(of: Set<Int>([1, 2])), _name: "nodes")
            let data = scope.parameter(as: Set<Int>.self,
                in: NonEmptySubsets(of: Set<Int>([2, 3])), _name: "data")
            Symmetry(_name: "Groups", independently: nodes, data)
        }
        do {
            _ = try spec.compile()
            Issue.record("Independent symmetry accepted overlapping groups")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidSymmetryDeclaration)
            #expect(diagnostic.expected == "two nonempty disjoint symmetry domains")
        } catch {
            Issue.record("Unexpected compilation error: \(error)")
        }
    }

    @Test("Configured symmetry cannot bypass nonempty atomic member admission")
    func configuredMembersMustBeNonemptyAndAtomic() {
        let empty = TLASpec("EmptyConfiguredSymmetry") { scope in
            let members = scope.parameter(as: Set<Int>.self,
                in: Set<Set<Int>>([Set<Int>()]))
            Symmetry(_name: "Members", members)
        }
        let composite = TLASpec("CompositeConfiguredSymmetry") { scope in
            let members = scope.parameter(as: Set<[Int]>.self,
                in: Set<Set<[Int]>>([Set<[Int]>([[1], [2]])]))
            Symmetry(_name: "Members", members)
        }
        let subsetsIncludingEmpty = TLASpec("EmptySubsetSymmetry") { scope in
            let members = scope.parameter(as: Set<Int>.self,
                in: Subsets(of: Set<Int>([1, 2])))
            Symmetry(_name: "Members", members)
        }
        let compositeSubsets = TLASpec("CompositeSubsetSymmetry") { scope in
            let members = scope.parameter(as: Set<[Int]>.self,
                in: NonEmptySubsets(of: Set<[Int]>([[1], [2]])))
            Symmetry(_name: "Members", members)
        }
        let possiblyEmptySource = TLASpec("EmptyDependentSymmetry") { scope in
            let candidates = scope.parameter(as: Set<Int>.self,
                in: Subsets(of: Set<Int>([1, 2])), _name: "candidates")
            let members = scope.parameter(as: Set<Int>.self,
                in: NonEmptySubsets(of: candidates), _name: "members")
            Symmetry(_name: "Members", members)
        }
        for (spec, reason) in [(empty, "an empty domain"),
                               (composite, "composite symmetry member"),
                               (subsetsIncludingEmpty, "an empty domain"),
                               (possiblyEmptySource, "an empty domain"),
                               (compositeSubsets, "composite symmetry member")] {
            do {
                _ = try spec.compile()
                Issue.record("Invalid configured symmetry domain compiled")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.code == .invalidSymmetryDeclaration)
                #expect(diagnostic.path == "symmetrySets[0].values")
                #expect(diagnostic.actual.contains(reason))
            } catch {
                Issue.record("Unexpected compilation error: \(error)")
            }
        }
    }
}
