import SwiftTLA
import SwiftTLADeclarations

@TLALibrary
public enum NestedInnerLibrary {
    public static func inner(_ value: Bool) -> Bool { !value }
}

@TLALibrary
public enum NestedOuterLibrary {
    public static func outer(_ value: Bool) -> Bool { invert(value) }

    private static func invert(_ value: Bool) -> Bool { NestedInnerLibrary.inner(value) }
}
