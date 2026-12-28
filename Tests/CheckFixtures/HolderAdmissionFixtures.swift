import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct AdmissionChild {
    private(set) var entered = false

    @Action mutating func begin() throws {
        try #when(!entered)
        entered = true
    }
}

@TLAModel
struct AdmissionHolder<Key: TLAKey> {
    let keys: Set<Key>
    @Owned private(set) var child = AdmissionChild()
    @TLAName("self_started") private(set) var ran = false

    init(keys: Set<Key>) {
        self.keys = keys
    }

    @Action mutating func begin(@In(\Self.keys) key: Key, flag: Bool) throws {
        try child.begin()
        ran = flag
    }
}
