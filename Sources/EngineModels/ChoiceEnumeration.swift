import SwiftTLA
import SwiftTLAMacros

/// Visit every combination of choices in the order in which the author offers them.
///
/// ## Two forms of enumeration
///
/// An authored action may ask for several values through `#oneOf`. The choices can depend on previous ones. For instance, a choice of two roles might lead to a choice of three permitted actions for one role and a single action for the other. The runtime has to visit all four resulting paths, in order.
///
/// `ChoiceScript` records each run's selected indices in `taken` and each choice's number of possible values in `sizes`. A script supplies the index to use at each position. Indices start at zero. Once the script ends, each further choice takes index zero.
///
/// `nextScript(taken:sizes:)` advances the last choice with another available value, then drops the choices after it. Those later choices will be computed again by the action. `hasNext(taken:sizes:)` is false when the run has no such choice. This is like an odometer with the rightmost digit advancing first, except that the number of values available at a later digit can depend on earlier digits.
///
/// The runtime traversal `ChoiceEnumeration.forEachCombination` uses these generated decisions for a fixed list of dimensions. The last dimension varies fastest. With sizes [2, 2], it visits [0, 0], [0, 1], [1, 0], [1, 1]. Zero dimensions have one combination, the empty list. A dimension with zero values makes the product empty. The runtime uses this traversal for power sets, finite function values and system Cartesian combinations. `FiniteDomainOperations` handles separate decisions about size and how to sample or represent those domains.
///
/// The helper also decides how far to retain cached choice orders after changing the script, whether a choice position already has an order, and whether a previous sampled draw can be reused. Host code handles the values and the actual drawing.
///
/// ## The finite model
///
/// The configuration represents a method as a finite tree. Node 1 is the start. At node `n`, `offered[n - 1]` is the number of values offered and `first[n - 1]` is the ID of the first child. The children have consecutive IDs. A zero offered count is an end of a run. Every non-root node has one parent, and every child has a larger ID than its parent.
///
/// `ask` follows a script choice at the current node. It records the choice and the choice's size. At a leaf, `endRun` increments its visit count in `ended` and either starts the next run or finishes. The model also remembers which choice nodes supplied the retained cached orders.
///
/// `scriptNamesOfferedValues` and `cachedOrdersFollowTheScript` check that indices and cached orders agree with the choices encountered. `noCombinationRunsTwice` checks that no leaf receives two runs. `everyCombinationRuns` checks that every leaf was reached when the enumeration stops. `terminates` checks that the enumeration eventually finishes under the model's fairness assumption. The claims concern every path of the supplied finite tree.
///
/// The steps of `ChoiceScript.advance` (ChoiceScript.swift) and where each one is here:
///
/// | Statement of `advance`                                         | Here |
/// |----------------------------------------------------------------|------|
/// | `while let last = run.taken.last`                              | `lastMovable`: from the last choice back |
/// | `if last + 1 < run.sizes[run.taken.count - 1]`                 | `lastMovable`: the first choice from the end with another value |
/// | `run.taken[run.taken.count - 1] = last + 1`, `swap(&run.script, &run.taken)` | `nextScript` |
/// | `run.taken.removeLast()`                                       | `nextScript`: the choices after it are dropped |
/// | `return false`                                                 | `hasNext` is false |
@Fair
@TLAModel
package struct ChoiceEnumeration {
    package enum Phase: String, CaseIterable, Sendable {
        case running, done
    }

    /// For each node of the choice tree, how many values it offers; zero ends a run.
    package let offered: [Int]
    /// For each node, its first child: the node index zero leads to.
    package let first: [Int]

    /// The script of the run in progress.
    private(set) package var script: [Int] = []
    /// The indices the run in progress has taken, in order.
    private(set) package var taken: [Int] = []
    /// The number of values each choice of the run in progress offered.
    private(set) package var sizes: [Int] = []
    /// Number of cached choice-order slots. A cache entry survives only while the choices before it stay the same.
    private(set) package var orderCount: Int = 0
    private(set) package var orderNodes: [Int] = []
    /// The node the run in progress has reached.
    private(set) package var node: Int = 1
    /// For each node, the number of runs that ended there.
    private(set) package var ended: [Int]
    private(set) package var phase: Phase = .running

    init(offered: [Int], first: [Int]) {
        self.offered = offered
        self.first = first
        ended = Array(repeating: 0, count: offered.count)
    }

    // A tree: every child is a later node, and every node but the first is the child of exactly one choice.
    @Assumption var validConfiguration: Bool {
        let shape: Bool = offered.count >= 1 && first.count == offered.count
        let childrenInRange: Bool = shape && (0..<offered.count).allSatisfy { place in
            let width: Int = offered[place]
            return width >= 0 && (width == 0
                || (first[place] > place + 1 && first[place] + width - 1 <= offered.count))
        }
        return childrenInRange && (2..<offered.count + 1).allSatisfy { place in
            let parents = (0..<offered.count).filter { parent in
                let width = offered[parent]
                return width > 0 && first[parent] <= place && place < first[parent] + width
            }
            return parents.count == 1
        }
    }

    /// The position after the last choice, counting from one, that has another value, from position `from` back; zero
    /// when none has.
    static func lastMovable(taken: [Int], sizes: [Int], from: Int) -> Int {
        from == 0 ? 0 : (taken[from - 1] + 1 < sizes[from - 1] ? from : lastMovable(taken: taken, sizes: sizes, from: from - 1))
    }

    /// Whether a run that took `taken` among `sizes` values has a next run.
    static func hasNext(taken: [Int], sizes: [Int]) -> Bool {
        lastMovable(taken: taken, sizes: sizes, from: taken.count) > 0
    }

    /// The script of the run after one that took `taken` among `sizes` values. Only when `hasNext` is true.
    static func nextScript(taken: [Int], sizes: [Int]) -> [Int] {
        let moved = lastMovable(taken: taken, sizes: sizes, from: taken.count)
        return (1..<moved + 1).map { position in position == moved ? taken[position - 1] + 1 : taken[position - 1] }
    }

    /// One empty-dimensional product still has one combination, while a dimension with no values has none.
    static func hasCombination(sizes: [Int]) -> Bool {
        sizes.allSatisfy { count in offersChoice(count: count) }
    }

    static func fullScript(script: [Int], dimensions: Int) -> [Int] {
        (0..<dimensions).map { position in choiceIndex(script: script, position: position) }
    }

    static func offersChoice(count: Int) -> Bool { count > 0 }

    static func choiceIndex(script: [Int], position: Int) -> Int {
        position < script.count ? script[position] : 0
    }

    static func retainedOrderCount(orders: Int, scriptLength: Int) -> Int {
        orders < scriptLength ? orders : scriptLength
    }

    static func rememberedOrderCount(orders: Int, position: Int) -> Int {
        orders > position ? orders : position + 1
    }

    static func hasCachedOrder(orders: Int, position: Int) -> Bool { position < orders }

    static func reusesDraw(hasDraw: Bool, stillMember: Bool) -> Bool { hasDraw && stillMember }

    /// The run in progress asks its next choice and takes the value its script names, or the first.
    @Action mutating func ask() throws {
        try #when(phase == .running && Self.offersChoice(count: offered[node - 1]))
        let index = Self.choiceIndex(script: script, position: taken.count)
        if !Self.hasCachedOrder(orders: orderCount, position: taken.count) {
            orderNodes.append(node)
        }
        orderCount = Self.rememberedOrderCount(orders: orderCount, position: taken.count)
        taken.append(index)
        sizes.append(offered[node - 1])
        node = first[node - 1] + index
    }

    /// The run in progress ends; the next one starts, or the enumeration stops.
    @Action mutating func endRun() throws {
        try #when(phase == .running && offered[node - 1] == 0)
        ended[node - 1] += 1
        if Self.hasNext(taken: taken, sizes: sizes) {
            let next = Self.nextScript(taken: taken, sizes: sizes)
            script = next
            orderCount = Self.retainedOrderCount(orders: orderCount, scriptLength: next.count)
            orderNodes = (0..<orderCount).map { position in orderNodes[position] }
            taken = []
            sizes = []
            node = 1
        } else {
            phase = .done
        }
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws {
        try #when(phase == .done)
    }

    // A script only names a value its choice offers.
    @Invariant var scriptNamesOfferedValues: Bool {
        taken.count == sizes.count
            && (0..<taken.count).allSatisfy { position in taken[position] >= 0 && taken[position] < sizes[position] }
    }

    /// Follow the prefix from the root to establish which node owns each cached choice order.
    func prefixNode(at position: Int, from current: Int, depth: Int) -> Int {
        let index = depth == position ? 0 : (depth < taken.count ? taken[depth] : script[depth])
        return depth == position ? current : (offered[current - 1] <= index ? 0
            : prefixNode(at: position, from: first[current - 1] + index, depth: depth + 1))
    }

    @Invariant var cachedOrdersFollowTheScript: Bool {
        orderCount == (script.count > taken.count ? script.count : taken.count)
            && orderNodes.count == orderCount
            && (0..<orderCount).allSatisfy { position in orderNodes[position] == prefixNode(at: position, from: 1, depth: 0) }
    }

    @Invariant var noCombinationRunsTwice: Bool {
        (0..<offered.count).allSatisfy { place in ended[place] <= 1 }
    }

    @Invariant var everyCombinationRuns: Bool {
        phase != .done || (0..<offered.count).allSatisfy { place in offered[place] > 0 || ended[place] == 1 }
    }

    @Temporal var terminates: TemporalProperty { .eventually(phase == .done) }
}
