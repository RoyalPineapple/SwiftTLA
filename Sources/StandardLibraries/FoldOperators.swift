import SwiftTLA
import SwiftTLADeclarations

/// Finite folds whose order is determined by the supplied choice operator.
@TLALibrary
public enum FoldOperators {
    /// Selects one member from each nonempty remainder, maps it, and combines it with the result for the smaller set.
    /// The choice operator must return a member of its input.
    public static func mapThenFoldSet<Element: Hashable, Mapped, Result>(
        _ combine: (Mapped, Result) -> Result, base: Result, mapping: (Element) -> Mapped,
        choose: (Set<Element>) -> Element, over elements: Set<Element>
    ) -> Result {
        func iter(_ elements: Set<Element>) -> Result {
            guard !elements.isEmpty else { return base }
            let selected = choose(elements)
            return combine(mapping(selected), iter(elements.subtracting(Set([selected]))))
        }
        return iter(elements)
    }
}
