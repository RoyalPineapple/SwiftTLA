/// `N` values, with `N` in the type: TLA+'s `[1..N -> Element]`, stored inline.
///
/// Swift 6.4's `InlineArray` is neither `Equatable` nor `Hashable`, so a model's `State` cannot hold one
/// directly; the product would need this wrapper (or a generated `==` and `hash(into:)`).
struct Slots<let N: Int, Element: Hashable & Sendable>: Hashable, Sendable {
    private(set) var storage: InlineArray<N, Element>

    init(repeating value: Element) { storage = InlineArray(repeating: value) }

    subscript(index: Bounded<1, N>) -> Element {
        get { storage[index.value - 1] }
        set { storage[index.value - 1] = newValue }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.storage.indices.allSatisfy { lhs.storage[$0] == rhs.storage[$0] }
    }

    func hash(into hasher: inout Hasher) {
        for index in storage.indices { hasher.combine(storage[index]) }
    }

    var elements: [Element] { storage.indices.map { storage[$0] } }
}
