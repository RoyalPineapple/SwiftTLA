import DeliMenu
import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

@main @TLAModelPlugin(MenuItem.self, Buzzer.self)
struct MenuPlugin {}
