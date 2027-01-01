/// Zero-indexed sequences, as in the upstream `ZSequences` TLA+ module.
public enum ZSequences {
  /// Every zero-indexed word with length from zero through `maximumLength` over the supplied alphabet.
  /// A struct model's calls share one bound, exported as the imported `ZSequences.Nat` override.
  public static func words<Alphabet: Sequence>(
    over elements: Alphabet, maximumLength: Int
  ) -> Set<[Int: Alphabet.Element]> where Alphabet.Element: Hashable {
    guard maximumLength >= 0 else { return [] }
    let alphabet = Set(elements)
    return (0...maximumLength).reduce(into: []) { words, length in
      words.formUnion(Dictionary.all(from: 0..<length, to: alphabet))
    }
  }
}
