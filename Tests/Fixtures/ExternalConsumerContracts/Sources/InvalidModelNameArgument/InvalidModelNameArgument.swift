import SwiftTLA
import SwiftTLAMacros

// The old spelling of a module name: a leftover is a compile error that shows `@TLAName`.
@TLAModel(named: "Published")
struct InvalidModelNameArgument {
    private(set) var count = 0

    @Action mutating func step() { count += 1 }
}
