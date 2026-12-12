import SharedTypeFixtures
import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

@main @TLAModelPlugin(CounterLibrary.self, NestedOuterLibrary.self, NestedInnerLibrary.self)
struct LibraryFixturePlugin {}
