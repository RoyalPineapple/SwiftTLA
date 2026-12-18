import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PreferredFormalDictionarySurface {
  typealias Flags = FormalDictionary<Int, Bool>

  private(set) var flags: Flags = [0: true, 2: false]
  private(set) var value: Int = anyOf(1...2)

  static var initial: State { .init(flags: [0: true, 2: false], value: 2) }

  @Action("copyFlag") mutating func copyFlag() { flags[2] = flags[0]! }
}
