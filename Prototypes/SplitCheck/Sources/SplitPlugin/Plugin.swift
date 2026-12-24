import SplitShared
import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

// Every @TLAShared type in SplitShared, so models in every system can name them.
@main @TLAModelPlugin(
    MenuItem.self, Buzzer.self,
    Customer.self, Amount.self,
    Car.self, Bay.self,
    Reader.self, Book.self,
    Level.self
)
struct SplitPlugin {}
