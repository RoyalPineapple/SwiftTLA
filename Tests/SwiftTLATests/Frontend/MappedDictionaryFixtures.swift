import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ChainedDictionaryMapping {
    private(set) var offset = 0
    private(set) var copied: [Int: Bool] = [1: false, 2: false]

    var shifted: [Int: Int] {
        Dictionary(uniqueKeysWithValues: (1...2).map { key in (key, key + offset) })
    }

    var selected: [Int: Bool] {
        Dictionary(uniqueKeysWithValues: (1...2).map { key in
            (key, Set([2, 4]).contains(shifted[key]!))
        })
    }

    @TLAName("Advance") @Action mutating func advance() {
        offset += 1
        copied = selected
    }
}
