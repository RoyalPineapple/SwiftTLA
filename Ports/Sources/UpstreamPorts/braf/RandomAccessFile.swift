// The abstract file used by BufferedRandomAccessFile's refinement. Offsets start at zero.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/braf/BufferedRandomAccessFile.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "RandomAccessFile")
package struct RandomAccessFileModel {
    package enum Byte: CaseIterable {
        @TLAName("A") case a
        @TLAName("B") case b
        @TLAName("ArbitrarySymbol") case arbitrary
        package static var defaultValue: Self { .arbitrary }
    }
    package struct FileArray: Hashable, Sendable {
        package let elems: [Byte]
    }
    @TLAName("MaxOffset") package let maxOffset: Int
    @TLAName("Symbols") @TLADomain(Set<Set<Byte>>([[.a, .b]])) package let symbols: Set<Byte>

    @TLAName("file_content") private(set) package var content: FileArray = FileArray(elems: [])
    @TLAName("file_pointer") private(set) package var pointer = 0

    var bytes: Set<Byte> { symbols.union([Byte.arbitrary]) }
    var offsets: ClosedRange<Int> { 0...maxOffset }
    var arguments: Set<FileArray> {
        Set(Array.all(of: bytes, counts: 1...maxOffset).map { FileArray(elems: $0) })
    }

    @TLAName("Seek") @Action mutating func seek(@In(\Self.offsets) offset: Int) {
        pointer = offset
    }

    @TLAName("SetLength") @Action mutating func setLength(@In(\Self.offsets) length: Int) throws {
        // Truncating past the cursor fixes it at EOF. The published spec permits any offset otherwise.
        let nextPointer = try oneOf(offsets)
        try require(content.elems.count <= length || pointer <= length || nextPointer == length)
        content = FileArray(elems: (0..<length).map { index in
            index < content.elems.count ? content.elems[index] : Byte.arbitrary
        })
        pointer = nextPointer
    }

    @TLAName("Read") @Action mutating func read(@In(\Self.arguments) data: FileArray) throws {
        try require(pointer + data.elems.count <= content.elems.count)
        try require((0..<data.elems.count).allSatisfy { index in
            data.elems[index] == content.elems[pointer + index]
        })
        pointer = pointer + data.elems.count
    }

    @TLAName("Write") @Action mutating func write(@In(\Self.arguments) data: FileArray) throws {
        try require(pointer + data.elems.count <= maxOffset)
        let end = pointer + data.elems.count
        let length = content.elems.count >= end ? content.elems.count : end
        content = FileArray(elems: (0..<length).map { index in
            index >= pointer && index < end ? data.elems[index - pointer]
                : index < content.elems.count ? content.elems[index] : Byte.arbitrary
        })
        pointer = pointer + data.elems.count
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Array.all(of: bytes).contains(content.elems) && content.elems.count <= maxOffset && offsets.contains(pointer)
    }
}

package enum RandomAccessFileChecks {
    package static var fileContract: RandomAccessFileModel.Machine.ValidationScenario {
        get throws {
            try .run("FileContract",
                configuration: .init(maxOffset: 3, symbols: [.a, .b]), checking: [.TypeOK])
        }
    }
}
