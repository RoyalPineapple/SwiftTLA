import SwiftTLA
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

    /// The distinct values in the function's image.
    public static func range<Key: Hashable, Value: Hashable>(_ function: [Key: Value]) -> Set<Value> {
        Swift.Set(function.keys.map { key in function[key]! })
    }

    /// Keep exactly the requested domain. The function must define each requested key.
    public static func restrict<Key: Hashable, Value>(_ function: [Key: Value], _ domain: Set<Key>) -> [Key: Value] {
        Swift.Dictionary(uniqueKeysWithValues: domain.map { key in (key, function[key]!) })
    }
}
