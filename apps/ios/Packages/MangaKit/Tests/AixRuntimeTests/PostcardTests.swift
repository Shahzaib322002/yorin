import Testing
@testable import AixRuntime

struct PostcardTests {
    @Test func roundTripsPrimitives() throws {
        let bytes = PostcardWriter.encode { writer in
            writer.int(-3)
            writer.varint(300)
            writer.string("héllo")
            writer.optionalString(nil)
            writer.f32(1.5)
            writer.bool(true)
        }
        var reader = PostcardReader(bytes)
        #expect(try reader.int() == -3)
        #expect(try reader.varint() == 300)
        #expect(try reader.string() == "héllo")
        #expect(try reader.optionalString() == nil)
        #expect(try reader.f32() == 1.5)
        #expect(try reader.bool())
        #expect(reader.isAtEnd)
    }
}
