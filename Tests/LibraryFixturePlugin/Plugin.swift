import SharedTypeFixtures
import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLAModelExpansion

@main @TLAModelPlugin(CounterLibrary.self)
struct LibraryFixturePlugin {}
