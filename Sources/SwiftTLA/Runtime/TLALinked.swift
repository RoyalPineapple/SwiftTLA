/// An authored `@TLALibrary` available to the model compiler and the gate.
/// Client targets import shared declarations by their ordinary Swift names.
public protocol TLALinked: SendableMetatype {
    /// The Swift name a model uses for the declaration.
    static var tlaSwiftName: String { get }
    /// The library's helper functions and nested types, as Swift source.
    static var tlaSource: String { get }
}
