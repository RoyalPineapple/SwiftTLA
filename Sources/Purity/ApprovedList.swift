// Each row is an exact demangled signature, which is often longer than a line.
// swiftlint:disable line_length
/// The standard-library functions an untranslated action may call, by their exact demangled signature, with what
/// each leans on: `value` (nothing), `walks` (the order of what it walks), `sorts` (a total `<`), `hashes` (a
/// lawful `==` and hash). One row per signature: `signature<TAB>kind<TAB>why it is safe`. A signature that is not here is
/// refused. Adding one is a decision, with its reason on its row.
extension PurityScan {
    public static let approvedList: [String: Kind] = {
        var list: [String: Kind] = [:]
        for row in rows.split(separator: "\n") {
            let columns = row.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count >= 2, let kind = Kind(rawValue: String(columns[1])) else { continue }
            list[String(columns[0])] = kind
        }
        return list
    }()

    private static let rows = """
        Swift.Bool.toggle() -> ()	value	negates self
        static Swift.Bool.|| infix(Swift.Bool, @autoclosure () throws -> Swift.Bool) throws -> Swift.Bool	value	boolean or
        static Swift.Int.% infix(Swift.Int, Swift.Int) -> Swift.Int	value	arithmetic; traps on zero, which the check finds
        static Swift.Int.* infix(Swift.Int, Swift.Int) -> Swift.Int	value	arithmetic; traps on overflow
        static Swift.Int.+ infix(Swift.Int, Swift.Int) -> Swift.Int	value	arithmetic; traps on overflow
        static Swift.Int.+= infix(inout Swift.Int, Swift.Int) -> ()	value	arithmetic; traps on overflow
        static Swift.Int.< infix(Swift.Int, Swift.Int) -> Swift.Bool	value	comparison
        static Swift.Int.== infix(Swift.Int, Swift.Int) -> Swift.Bool	value	comparison
        static Swift.Int.> infix(Swift.Int, Swift.Int) -> Swift.Bool	value	comparison
        static Swift.Double.* infix(Swift.Double, Swift.Double) -> Swift.Double	value	IEEE arithmetic, same on every run
        Swift.Int.init(Swift.Double) -> Swift.Int	value	conversion; traps out of range
        (extension in Swift):Swift.FixedWidthInteger.init(Swift.String) -> Swift.Optional<A>	value	parsing
        static (extension in Swift):Swift.Comparable.... infix(A, A) -> Swift.ClosedRange<A>	value	builds a range; calls the type's own <, which is scanned
        static (extension in Swift):Swift.Comparable...< infix(A, A) -> Swift.Range<A>	value	builds a range
        static (extension in Swift):Swift.Optional<A where A: Swift.Equatable>.== infix(Swift.Optional<A>, Swift.Optional<A>) -> Swift.Bool	value	calls the wrapped type's ==, which is scanned
        Swift.?? infix<A where A: ~Swift.Copyable>(__owned Swift.Optional<A>, @autoclosure () throws -> A) throws -> A	value	default for nil
        Swift.Optional.flatMap<A, B where A1: Swift.Error, B1: ~Swift.Copyable>((A) throws(A1) -> Swift.Optional<B1>) throws(A1) -> Swift.Optional<B1>	value	runs the given closure, which is scanned
        Swift.Array.subscript(Swift.Int) -> A	value	element at an index; traps out of range
        Swift.Array.init<A where A == A1.Element, A1: Swift.Sequence>(A1) -> Swift.Array<A>	walks	copies in the source's order
        (extension in Swift):Swift.Collection.first : Swift.Optional<A.Element>	walks	first in the collection's order
        (extension in Swift):Swift.Collection< where A.Iterator == Swift.IndexingIterator<A>>.makeIterator() -> Swift.IndexingIterator<A>	walks	for-in over an ordered collection
        Swift.IndexingIterator.next() -> Swift.Optional<A.Element>	walks	for-in step
        (extension in Swift):Swift.Sequence.reduce<A>(A1, (A1, A.Element) throws -> A1) throws -> A1	walks	folds in order
        (extension in Swift):Swift.Sequence< where A.Element: Swift.Comparable>.sorted() -> Swift.Array<A.Element>	sorts	same answer in any order when the element's < is a total order
        Swift.Dictionary.subscript(A) -> Swift.Optional<B>	hashes	lookup by key
        Swift.Dictionary.values : Swift.Dictionary<A, B>.Values	value	a view; walking it is checked where it is walked
        Swift.String.count : Swift.Int	value	length
        Swift.String.hasPrefix(Swift.String) -> Swift.Bool	value	comparison
        Swift.Set.init<A where A == A1.Element, A1: Swift.Sequence>(__owned A1) -> Swift.Set<A>	hashes	collects the elements; which duplicates merge leans on the element's == and hash
        (extension in Swift):Swift.Collection.map<A, B where B1: Swift.Error>((A.Element) throws(B1) -> A1) throws(B1) -> Swift.Array<A1>	walks	maps in the source's order
        Swift.Array.init(arrayLiteral: A...) -> Swift.Array<A>	value	an array literal
        Swift.Set.init(arrayLiteral: A...) -> Swift.Set<A>	hashes	a set literal
        Swift.Dictionary.init(dictionaryLiteral: (A, B)...) -> Swift.Dictionary<A, B>	hashes	a dictionary literal
        Swift._allocateUninitializedArray<A>(Builtin.Word) -> (Swift.Array<A>, Builtin.RawPointer)	value	how Swift lowers an array literal
        Swift._finalizeUninitializedArray<A>(__owned Swift.Array<A>) -> Swift.Array<A>	value	how Swift lowers an array literal
        Swift._assertionFailure(_: Swift.StaticString, _: Swift.StaticString, file: Swift.StaticString, line: Swift.UInt, flags: Swift.UInt32) -> Swift.Never	value	a trap, which the check reports
        Swift.String.init(_builtinStringLiteral: Builtin.RawPointer, utf8CodeUnitCount: Builtin.Word, isASCII: Builtin.Int1) -> Swift.String	value	how Swift lowers a string literal
        static (extension in Swift):Swift.Comparable.<= infix(A, A) -> Swift.Bool	value	default, calls the type's own <, which is walked
        static (extension in Swift):Swift.Comparable.> infix(A, A) -> Swift.Bool	value	default, calls the type's own <
        static (extension in Swift):Swift.Comparable.>= infix(A, A) -> Swift.Bool	value	default, calls the type's own <
        SwiftTLA._when(Swift.Bool, Swift.StaticString) throws(SwiftTLA.Refusal) -> ()	value	what #when expands to: refuses the step when false
        SwiftTLA._anyMember<A where A: Swift.Collection, A.Element: Swift.Sendable>(_: A, _: Swift.String, choices: Swift.Optional<SwiftTLA.ChoiceScript>) throws(SwiftTLA.Refusal) -> Swift.Optional<A.Element>	value	what `first` on a Set or Dictionary becomes in a check: tries every member
        (extension in Swift):Swift.Collection.isEmpty : Swift.Bool	value	whether there are no elements
        Swift.Array.count : Swift.Int	value	number of elements
        Swift.Set.isEmpty : Swift.Bool	value	whether there are no members
        Swift.Dictionary.isEmpty : Swift.Bool	value	whether there are no entries
        Swift.Array.isEmpty : Swift.Bool	value	whether there are no elements
        Swift.Set.count : Swift.Int	value	number of elements
        Swift.Dictionary.count : Swift.Int	value	number of entries
        Swift.Set.contains(A) -> Swift.Bool	hashes	membership
        (extension in Swift):Swift.Sequence< where A.Element: Swift.Equatable>.contains(A.Element) -> Swift.Bool	value	membership by the element's ==, which is scanned; same answer in any order
        (extension in Swift):Swift.Sequence.allSatisfy((A.Element) throws -> Swift.Bool) throws -> Swift.Bool	value	runs the given closure, which is scanned; same answer in any order unless it throws
        (extension in Swift):Swift.RangeReplaceableCollection.removeFirst() -> A.Element	walks	takes the first in the collection's order; traps when empty
        (extension in Swift):Swift.RangeReplaceableCollection< where A: Swift.MutableCollection>.removeAll(where: (A.Swift.Sequence.Element) throws -> Swift.Bool) throws -> ()	walks	keeps the rest in order; runs the given closure, which is scanned
        Swift.Array.append(__owned A) -> ()	value	adds at the end
        Swift.Set.insert(__owned A) -> (inserted: Swift.Bool, memberAfterInsert: A)	hashes	adds a member
        Swift.Set.remove(A) -> Swift.Optional<A>	hashes	removes a member
        Swift.Dictionary.subscript.setter : (A) -> Swift.Optional<B>	hashes	sets or removes an entry
        static (extension in Swift):Swift.Array<A where A: Swift.Equatable>.== infix(Swift.Array<A>, Swift.Array<A>) -> Swift.Bool	value	element by element, with the element's ==, which is scanned
        static Swift.Set.== infix(Swift.Set<A>, Swift.Set<A>) -> Swift.Bool	hashes	same members
        static (extension in Swift):Swift.Dictionary< where B: Swift.Equatable>.== infix(Swift.Dictionary<A, B>, Swift.Dictionary<A, B>) -> Swift.Bool	hashes	same entries
        Swift._findStringSwitchCase(cases: Swift.Array<Swift.StaticString>, string: Swift.String) -> Swift.Int	value	how Swift lowers a switch over strings
        (extension in Swift):Swift.Error._code : Swift.Int	value	the default error code
        (extension in Swift):Swift.Error._domain : Swift.String	value	the default error domain, the type's name
        (extension in Swift):Swift.Error._userInfo : Swift.Optional<Swift.AnyObject>	value	the default, nil
        """
}
// swiftlint:enable line_length
