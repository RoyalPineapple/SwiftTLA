import SwiftTLA
import SwiftTLADeclarations

@TLALibrary
public enum CounterLibrary {
    public static func advance(_ value: Int) -> Int { plusOne(value) }

    private static func plusOne(_ value: Int) -> Int { value + 1 }

    public static func unused(_ value: Int) -> Int {
        var result = value
        result += 1
        return result
    }
}

public enum FirstLibraryNamespace {
    @TLALibrary
    public enum CounterLibrary {
        public static func advance(_ value: Int) -> Int { value + 101 }
        public static func contains(_ value: Int) -> Bool { value == 1 }
    }
}

public enum SecondLibraryNamespace {
    @TLALibrary
    public enum CounterLibrary {
        public static func advance(_ value: Int) -> Int { value + 202 }
        public static func contains(_ value: Int) -> Bool { value == 2 }
    }
}
