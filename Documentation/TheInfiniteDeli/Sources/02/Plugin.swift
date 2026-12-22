import DeliMenu
import SwiftCompilerPlugin
import SwiftSyntaxMacros
import SwiftTLA
import SwiftTLAModelExpansion

@main @TLAModelPlugin(MenuItem.self, Ticket.self, Buzzer.self, Sandwich.self)
struct MenuPlugin {}
