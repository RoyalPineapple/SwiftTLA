import SwiftTLADeclarations

/// Higher-order operations on finite functions represented by Swift dictionaries.
@TLALibrary
public enum FunctionOperators {
    /// Combine the values at each key of the first function. The second function must define those keys.
    public static func pointwise<Key: Hashable, Left, Right, Output>(
        _ left: [Key: Left], _ right: [Key: Right], _ combine: (Left, Right) -> Output
    ) -> [Key: Output] {
        Swift.Dictionary(uniqueKeysWithValues: left.keys.map { key in
            (key, combine(left[key]!, right[key]!))
        })
    }
}
