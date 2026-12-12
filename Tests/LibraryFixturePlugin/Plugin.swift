import SharedTypeFixtures
import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

@main @TLAModelPlugin(CounterLibrary.self)
struct LibraryFixturePlugin {}
