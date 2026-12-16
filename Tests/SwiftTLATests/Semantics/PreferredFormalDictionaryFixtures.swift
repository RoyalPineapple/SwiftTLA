import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PreferredFormalDictionarySurface {
  typealias Flags = FormalDictionary<Int, Bool>

  var flags: Flags = [0: true, 2: false]
  var value: Int = oneOf(1...2)

  static var initial: State { .init(flags: [0: true, 2: false], value: 2) }

  @Action("copyFlag") mutating func copyFlag() { flags[2] = flags[0]! }
}
