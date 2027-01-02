import SwiftTLA

// A model's `contains(where:)` and `allSatisfy` over a collection with no order of its own: in a check they test
// every member, so whether a member's test stops the program does not depend on the hash order (see `_MemberOrder`).
// These are the collection's own methods, so Swift picks them over `Sequence`'s.

@usableFromInline
func _anyMember<Members: Sequence>(_ members: Members, _ test: (Members.Element) throws -> Bool) rethrows -> Bool {
    guard _MemberOrder.testsEveryMember else {
        for member in members { if try test(member) { return true } }
        return false
    }
    var found = false
    for member in members { if try test(member) { found = true } }
    return found
}

@usableFromInline
func _everyMember<Members: Sequence>(_ members: Members, _ test: (Members.Element) throws -> Bool) rethrows -> Bool {
    guard _MemberOrder.testsEveryMember else {
        for member in members { if try !test(member) { return false } }
        return true
    }
    var failed = false
    for member in members { if try !test(member) { failed = true } }
    return !failed
}

extension Set {
    @inlinable public func contains(where test: (Element) throws -> Bool) rethrows -> Bool { try _anyMember(self, test) }
    @inlinable public func allSatisfy(_ test: (Element) throws -> Bool) rethrows -> Bool { try _everyMember(self, test) }
}

extension Dictionary {
    @inlinable public func contains(where test: (Element) throws -> Bool) rethrows -> Bool { try _anyMember(self, test) }
    @inlinable public func allSatisfy(_ test: (Element) throws -> Bool) rethrows -> Bool { try _everyMember(self, test) }
}

extension Dictionary.Keys {
    @inlinable public func contains(where test: (Element) throws -> Bool) rethrows -> Bool { try _anyMember(self, test) }
    @inlinable public func allSatisfy(_ test: (Element) throws -> Bool) rethrows -> Bool { try _everyMember(self, test) }
}

extension Dictionary.Values {
    @inlinable public func contains(where test: (Element) throws -> Bool) rethrows -> Bool { try _anyMember(self, test) }
    @inlinable public func allSatisfy(_ test: (Element) throws -> Bool) rethrows -> Bool { try _everyMember(self, test) }
}
