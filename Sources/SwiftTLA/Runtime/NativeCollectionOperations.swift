/// The mutation is compiled with the library's generic Array operations.
@_documentation(visibility: internal)
@inlinable public func _nativeSequenceAppendInPlace<Element>(_ buffer: inout [Element], _ element: Element) {
    buffer.append(element)
}

/// Inserting a member already present preserves the set.
@_documentation(visibility: internal)
@discardableResult
@inlinable public func _nativeSetInsert<Element: Hashable>(_ buffer: inout Set<Element>, _ element: Element) -> Bool {
    buffer.insert(element).inserted
}

/// Removing an absent member preserves the set.
@_documentation(visibility: internal)
@inlinable public func _nativeSetRemove<Element: Hashable>(_ buffer: inout Set<Element>, _ element: Element) {
    buffer.remove(element)
}

/// An EXCEPT replacement only changes a key the dictionary already maps.
@_documentation(visibility: internal)
@inlinable public func _nativeDictionaryReplaceInPlace<Storage: _NativeFunctionStorage>(
    _ buffer: inout Storage, at key: Storage.Key, with value: Storage.Value
) {
    buffer.replaceValue(value, forKey: key)
}

/// A key insertion adds a mapping or replaces its value while retaining the existing key.
@_documentation(visibility: internal)
@inlinable public func _nativeDictionaryInsertInPlace<Storage: _NativeFunctionStorage>(
    _ buffer: inout Storage, at key: Storage.Key, with value: Storage.Value
) {
    buffer.updateValue(value, forKey: key)
}

/// Removing an absent dictionary key preserves the dictionary.
@_documentation(visibility: internal)
@inlinable public func _nativeDictionaryRemoveInPlace<Storage: _NativeFunctionStorage>(_ buffer: inout Storage, at key: Storage.Key) {
    buffer[key] = nil
}

/// The generated caller validates the one-based index before publishing the replacement.
@_documentation(visibility: internal)
@inlinable public func _nativeSequenceReplaceInPlace<Element>(_ buffer: inout [Element], at index: Int, with value: Element) {
    buffer[index - 1] = value
}

/// The generated caller validates both one-based indices before publishing either replacement.
@_documentation(visibility: internal)
@inlinable public func _nativeSequenceSwapInPlace<Element>(_ buffer: inout [Element], at first: Int, and second: Int) {
    buffer.swapAt(first - 1, second - 1)
}

/// Read the old value of a validated one-based index for the generated rollback.
@_documentation(visibility: internal)
@inlinable public func _nativeSequenceElementAtCheckedIndex<Element>(_ sequence: [Element], at index: Int) -> Element {
    sequence[index - 1]
}

/// Validate an index against the actual sequence before any in-place write.
@_documentation(visibility: internal)
@inlinable public func _nativeCheckSequenceIndex<Element>(_ index: Int, in sequence: [Element]) throws {
    try _NativeMachineOperations.checkSequenceIndex(index, count: sequence.count)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSet<Values: Sequence, Result: SetAlgebra>(
    _ values: Values, as _: Result.Type
) -> Result where Values.Element == Result.Element {
    Result(values)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSetContains<Members: SetAlgebra>(_ members: Members, _ member: Members.Element) -> Bool {
    members.contains(member)
}

@_documentation(visibility: internal)
@inlinable public func _nativeIsSubset<Members: SetAlgebra>(_ left: Members, of right: Members) -> Bool {
    left.isSubset(of: right)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSetUnion<Members: SetAlgebra>(_ left: Members, _ right: Members) -> Members {
    left.union(right)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSetIntersection<Members: SetAlgebra>(_ left: Members, _ right: Members) -> Members {
    left.intersection(right)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSetDifference<Members: SetAlgebra>(_ left: Members, _ right: Members) -> Members {
    left.subtracting(right)
}

@_documentation(visibility: internal)
@inlinable public func _nativeUnionAll<Sets: Sequence>(_ sets: Sets) -> Sets.Element where Sets.Element: SetAlgebra {
    sets.reduce(into: Sets.Element()) { $0.formUnion($1) }
}

@_documentation(visibility: internal)
@inlinable public func _nativeCount<Values: Collection>(_ values: Values) -> Int { values.count }

@_documentation(visibility: internal)
@inlinable public func _nativeIsEmpty<Values: Collection>(_ values: Values) -> Bool { values.isEmpty }

@_documentation(visibility: internal)
@inlinable public func _nativeContains<Values: Sequence>(_ values: Values, _ value: Values.Element) -> Bool
where Values.Element: Equatable {
    values.contains(value)
}

@_documentation(visibility: internal)
@inlinable public func _nativeContains<Values: Sequence>(
    _ values: Values, where predicate: (Values.Element) throws -> Bool
) rethrows -> Bool {
    try values.contains(where: predicate)
}

@_documentation(visibility: internal)
@inlinable public func _nativeAllSatisfy<Values: Sequence>(
    _ values: Values, _ predicate: (Values.Element) throws -> Bool
) rethrows -> Bool {
    try values.allSatisfy(predicate)
}

@_documentation(visibility: internal)
@inlinable public func _nativeCount<Values: Sequence>(
    _ values: Values, where predicate: (Values.Element) throws -> Bool
) rethrows -> Int {
    var count = 0
    for value in values where try predicate(value) { count += 1 }
    return count
}

@_documentation(visibility: internal)
@inlinable public func _nativeFirst<Values: Sequence>(
    _ values: Values, where predicate: (Values.Element) throws -> Bool
) rethrows -> Values.Element? {
    try values.first(where: predicate)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFilter<Values: Sequence>(
    _ values: Values, _ predicate: (Values.Element) throws -> Bool
) rethrows -> [Values.Element] {
    try values.filter(predicate)
}

@_documentation(visibility: internal)
@inlinable public func _nativeMap<Values: Sequence, Result>(
    _ values: Values, _ transform: (Values.Element) throws -> Result
) rethrows -> [Result] {
    try values.map(transform)
}

@_documentation(visibility: internal)
@inlinable public func _nativeCompactMap<Values: Sequence, Result>(
    _ values: Values, _ transform: (Values.Element) throws -> Result?
) rethrows -> [Result] {
    try values.compactMap(transform)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFlatMap<Values: Sequence, Result: Sequence>(
    _ values: Values, _ transform: (Values.Element) throws -> Result
) rethrows -> [Result.Element] {
    try values.flatMap(transform)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSorted<Values: Sequence>(
    _ values: Values, by order: (Values.Element, Values.Element) -> Bool
) -> [Values.Element] {
    values.sorted(by: order)
}

@_documentation(visibility: internal)
@inlinable public func _nativeLexicographicallyPrecedes<Left: Sequence, Right: Sequence>(
    _ left: Left, _ right: Right, by order: (Left.Element, Left.Element) -> Bool
) -> Bool where Left.Element == Right.Element {
    left.lexicographicallyPrecedes(right, by: order)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFold<Element, Result>(
    _ values: [Element], fromRight: Bool, initial: Result, _ combine: (Result, Element) throws -> Result
) rethrows -> Result {
    if fromRight { return try values.reversed().reduce(initial, combine) }
    return try values.reduce(initial, combine)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceAppend<Element: Sendable>(_ sequence: [Element], _ element: Element) -> [Element] {
    _NativeMachineOperations.sequenceAppend(sequence, element)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceConcatenate<Element: Sendable>(_ left: [Element], _ right: [Element]) -> [Element] {
    _NativeMachineOperations.sequenceConcatenate(left, right)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceElement<Element: Sendable>(_ sequence: [Element], at index: Int) throws -> Element {
    try _NativeMachineOperations.sequenceElement(sequence, at: index)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceRemoving<Element: Sendable>(
    _ sequence: [Element], at index: Int
) throws -> [Element] {
    try _NativeMachineOperations.sequenceRemoving(sequence, at: index)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceReplacing<Element: Sendable>(
    _ sequence: [Element], at index: Int, with value: Element
) throws -> [Element] {
    try _NativeMachineOperations.sequenceReplacing(sequence, at: index, with: value)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceSwapping<Element: Sendable>(
    _ sequence: [Element], at first: Int, and second: Int
) throws -> [Element] {
    try _NativeMachineOperations.sequenceSwapping(sequence, at: first, and: second)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequencePrefix<Element: Sendable>(
    _ sequence: [Element], length: Int
) throws -> [Element] {
    try _NativeMachineOperations.sequencePrefix(sequence, length: length)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceHead<Element: Sendable>(_ sequence: [Element]) throws -> Element {
    try _NativeMachineOperations.sequenceHead(sequence)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceTail<Element: Sendable>(_ sequence: [Element]) throws -> [Element] {
    try _NativeMachineOperations.sequenceTail(sequence)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceDomain<Element: Sendable>(_ sequence: [Element]) -> Set<Int> {
    _NativeMachineOperations.sequenceDomain(sequence)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceElements<Element: Sendable>(_ function: [Int: Element]) throws -> [Element] {
    try _NativeMachineOperations.sequenceElements(function)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceElements<Element: Hashable & Sendable>(
    _ function: ZeroBasedSequence<Element>
) throws -> [Element] {
    try _NativeMachineOperations.sequenceElements(function)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceOffsets(length: Int) -> Range<Int> {
    _NativeMachineOperations.sequenceOffsets(length: length)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceUpdated<Element: Sendable>(
    _ sequence: [Element], at index: Int, to value: Element
) -> [Element] {
    _NativeMachineOperations.sequenceUpdated(sequence, at: index, to: value)
}

@_documentation(visibility: internal)
@inlinable public func _nativeSequenceFunctionValue<Element: Sendable>(
    at index: Int, in sequence: [Element]
) throws -> Element {
    try _NativeMachineOperations.sequenceFunctionValue(at: index, in: sequence)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFunctionValue<Function: _NativeFunctionStorage & Sendable>(
    at key: Function.Key, in function: Function
) throws -> Function.Value {
    try _NativeMachineOperations.functionValue(at: key, in: function)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFunctionContains<Function: _NativeFunctionStorage & Sendable>(
    _ function: Function, _ key: Function.Key
) -> Bool {
    _NativeMachineOperations.functionDomain(function, contains: key)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFunctionDomain<Key: Hashable, Value, Result: SetAlgebra>(
    _ function: [Key: Value], as _: Result.Type
) -> Result where Result.Element == Key {
    Result(function.keys)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFunctionDomain<Value: Hashable, Result: SetAlgebra>(
    _ function: ZeroBasedSequence<Value>, as _: Result.Type
) -> Result where Result.Element == Int {
    Result(function.keys)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFunctionDomain<KeyIdentity: _NativeSetIdentity, ValueIdentity: _NativeSetIdentity, Result: SetAlgebra>(
    _ function: _NativeDictionary<KeyIdentity, ValueIdentity>, as _: Result.Type
) -> Result where Result.Element == KeyIdentity.IdentifiedValue {
    Result(function.keys)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFunctionUpdated<Function: _NativeFunctionStorage & Sendable>(
    _ function: Function, at key: Function.Key, to value: Function.Value
) -> Function {
    _NativeMachineOperations.functionUpdated(function, at: key, to: value)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFunctionUpdatedIfChanged<Key: Hashable & Sendable, Value: Equatable & Sendable>(
    _ function: [Key: Value], at key: Key, to value: Value
) -> [Key: Value] {
    _NativeMachineOperations.functionUpdatedIfChanged(function, at: key, to: value)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFunctionInserting<Function: _NativeFunctionStorage & Sendable>(
    _ function: Function, key: Function.Key, value: Function.Value
) -> Function {
    _NativeMachineOperations.functionInserting(function, key: key, value: value)
}

@_documentation(visibility: internal)
@inlinable public func _nativeFunctionRemoving<Function: _NativeFunctionStorage & Sendable>(
    _ function: Function, key: Function.Key
) -> Function {
    _NativeMachineOperations.functionRemoving(function, key: key)
}

@_documentation(visibility: internal)
@inlinable public func _nativeChoose<Element: Sendable>(
    _ ordered: [Element], where predicate: (Element) throws -> Bool
) throws -> Element {
    try _NativeMachineOperations.choose(ordered, satisfying: predicate)
}

@_documentation(visibility: internal)
@inlinable public func _nativeDictionary<Entries: Sequence, Key: Hashable, Value>(
    _ entries: Entries, as _: [Key: Value].Type
) -> [Key: Value] where Entries.Element == (Key, Value) {
    Dictionary(uniqueKeysWithValues: entries)
}

@_documentation(visibility: internal)
@inlinable public func _nativeDictionary<Entries: Sequence, Key: _NativeSetIdentity, Value: _NativeSetIdentity>(
    _ entries: Entries, as _: _NativeDictionary<Key, Value>.Type
) -> _NativeDictionary<Key, Value> where Entries.Element == (Key.IdentifiedValue, Value.IdentifiedValue) {
    _NativeDictionary(uniqueKeysWithValues: entries)
}

@_documentation(visibility: internal)
@inlinable public func _nativeDictionary<Entries: Sequence, Value: TLAValueType & Hashable>(
    _ entries: Entries, as _: ZeroBasedSequence<Value>.Type
) -> ZeroBasedSequence<Value> where Entries.Element == (Int, Value) {
    ZeroBasedSequence(uniqueKeysWithValues: entries)
}

@_documentation(visibility: internal)
@inlinable public func _nativeDistinctMembers<Element: Sendable>(
    _ members: [Element], orderedBy order: (Element, Element) -> Bool
) -> [Element] {
    _NativeMachineOperations.distinctMembers(members, orderedBy: order)
}

@_documentation(visibility: internal)
public func _nativePowerSet<Values: Collection & SetAlgebra & Sendable, Result: SetAlgebra & Sendable>(
    _ values: Values, forming: Result.Type
) throws -> Result where Result.Element == Values {
    try _NativeMachineOperations.powerSet(values, forming: forming)
}

@_documentation(visibility: internal)
public func _nativeSequenceSet<Values: Collection & Sendable, Result: SetAlgebra & Sendable>(
    _ values: Values, forming: Result.Type
) throws -> Result where Values.Element: Sendable, Result.Element == [Values.Element] {
    try _NativeMachineOperations.sequenceSet(values, forming: forming)
}

@_documentation(visibility: internal)
public func _nativeFunctionSet<Domain: Collection & Sendable, Range: Collection & Sendable, Result: SetAlgebra & Sendable>(
    _ domain: Domain, _ range: Range, forming: Result.Type
) throws -> Result where Domain.Element: Sendable, Range.Element: Sendable,
    Result.Element: _NativeFiniteFunction & Sendable,
    Result.Element.Key == Domain.Element, Result.Element.Value == Range.Element {
    try _NativeMachineOperations.functionSet(domain, range, forming: forming)
}

@_documentation(visibility: internal)
public func _nativeRandomSubset<Values: Collection & SetAlgebra & Sendable>(_ count: Int, from values: Values) throws -> Values {
    try _NativeMachineOperations.randomSubset(upTo: count, from: values)
}

@_documentation(visibility: internal)
public func _nativeRandomElement<Values: Collection & SetAlgebra & Sendable>(from values: Values) throws -> Values.Element {
    try _NativeMachineOperations.randomElement(from: values)
}

@_documentation(visibility: internal)
public func _nativeRandomFunctionSubset<Domain: Collection & Sendable, Range: Collection & Sendable, Result: SetAlgebra & Collection & Sendable>(
    upTo count: Int, from domain: Domain, to range: Range, forming: Result.Type
) throws -> Result where Domain.Element: Sendable, Range.Element: Sendable,
    Result.Element: _NativeFiniteFunction & Sendable,
    Result.Element.Key == Domain.Element, Result.Element.Value == Range.Element {
    try _NativeMachineOperations.randomFunctionSubset(upTo: count, from: domain, to: range, forming: forming)
}

@_documentation(visibility: internal)
public func _nativeRandomSubsetInitialSupport<Values: Collection & SetAlgebra & Sendable>(
    upTo count: Int, from values: Values
) throws -> Values {
    try _NativeMachineOperations.randomSubsetInitialSupport(upTo: count, from: values)
}

@_documentation(visibility: internal)
public func _nativeRandomFunctionInitialSupport<Domain: Collection & Sendable, Range: Collection & Sendable, Result: SetAlgebra & Sendable>(
    upTo count: Int, from domain: Domain, to range: Range, forming: Result.Type
) throws -> Result where Domain.Element: Sendable, Range.Element: Sendable,
    Result.Element: _NativeFiniteFunction & Sendable,
    Result.Element.Key == Domain.Element, Result.Element.Value == Range.Element {
    try _NativeMachineOperations.randomFunctionInitialSupport(upTo: count, from: domain, to: range, forming: forming)
}

@_documentation(visibility: internal)
public func _nativeValidateRandomSubsetCount(_ count: Int) throws {
    try _NativeMachineOperations.validateRandomSubsetCount(count)
}

@_documentation(visibility: internal)
public func _nativeIntSum(_ values: [Int]) throws -> Int {
    try _NativeMachineOperations.sum(values)
}

@inlinable
package func nativeDomainMatches<Function: _NativeFunctionStorage, Keys: Collection>(
    _ function: Function, count: Int, expected keys: Keys
) -> Bool where Function.Key == Keys.Element {
    count == keys.count && keys.allSatisfy { function[$0] != nil }
}

@_documentation(visibility: internal)
@inlinable public func _nativeDomainMatches<Key: Hashable, Value, Keys: Collection>(
    _ function: [Key: Value], expected keys: Keys
) -> Bool where Key == Keys.Element {
    nativeDomainMatches(function, count: function.count, expected: keys)
}

@_documentation(visibility: internal)
@inlinable public func _nativeDomainMatches<Value: TLAValueType & Hashable, Keys: Collection>(
    _ function: ZeroBasedSequence<Value>, expected keys: Keys
) -> Bool where Keys.Element == Int {
    nativeDomainMatches(function, count: function.count, expected: keys)
}

@_documentation(visibility: internal)
@inlinable public func _nativeDomainMatches<Key: _NativeSetIdentity, Value: _NativeSetIdentity, Keys: Collection>(
    _ function: _NativeDictionary<Key, Value>, expected keys: Keys
) -> Bool where Key.IdentifiedValue == Keys.Element {
    nativeDomainMatches(function, count: function.count, expected: keys)
}

@inlinable
package func nativeIntegerDomainMatches<Keys: Collection>(_ keys: Keys, lower: Int, upper: Int) -> Bool where Keys.Element == Int {
    guard !keys.isEmpty else { return lower > upper }
    let last = lower.addingReportingOverflow(keys.count - 1)
    return !last.overflow && last.partialValue == upper && keys.allSatisfy { lower <= $0 && $0 <= upper }
}

@_documentation(visibility: internal)
@inlinable public func _nativeIntegerDomainMatches<Value>(_ function: [Int: Value], lower: Int, upper: Int) -> Bool {
    nativeIntegerDomainMatches(function.keys, lower: lower, upper: upper)
}

@_documentation(visibility: internal)
@inlinable public func _nativeIntegerDomainMatches<Value: TLAValueType & Hashable>(
    _ function: ZeroBasedSequence<Value>, lower: Int, upper: Int
) -> Bool {
    nativeIntegerDomainMatches(function.keys, lower: lower, upper: upper)
}

@_documentation(visibility: internal)
@inlinable public func _nativeIntegerDomainMatches<Key: _NativeSetIdentity, Value: _NativeSetIdentity>(
    _ function: _NativeDictionary<Key, Value>, lower: Int, upper: Int
) -> Bool where Key.IdentifiedValue == Int {
    nativeIntegerDomainMatches(function.keys, lower: lower, upper: upper)
}
