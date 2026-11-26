import Foundation
import Testing
@testable import ZtickiesCore

struct LosslessJSONTests {
    @Test func stringsAndNestedValuesRoundTrip() throws {
        let source = Data(#"{"text":"quote \" and slash \\ and café العربية \uD83D\uDE03","mixed":[true,false,null,{"x":-1.2500E+1000,"tiny":1e-1000}]}"#.utf8)
        let value = try JSONValue.parse(source)
        #expect(try JSONValue.parse(value.encodedData()) == value)
        if case .object(let object) = value {
            #expect(object["text"]?.string == "quote \" and slash \\ and café العربية 😃")
        } else { Issue.record("Expected an object") }
    }

    @Test(arguments: ["01", "-01", "1.", "1e", "1e+", "+1", "NaN", "Infinity", "true false", "[1 2]", "{\"x\" 1}", "{\"x\":1", "[1,]", "{\"x\":1,}", "\"unclosed", "\"\\q\"", "[", "{", "[1]junk"])
    func malformedJSONIsRejected(_ source: String) {
        #expect(throws: (any Error).self) { _ = try JSONValue.parse(Data(source.utf8)) }
    }

    @Test(arguments: ["0", "-0", "12", "0.125", "-1.2E-1000", "1e+1000", "12345678901234567890123456789012345678901234567890"])
    func numberLexemesArePreserved(_ source: String) throws {
        #expect(try JSONValue.parse(Data(source.utf8)).encodedData() == Data(source.utf8))
    }

    @Test func versionOneIsRecognizedWithoutRounding() throws {
        for token in ["1", "1.0", "10e-1", "0.1e1", "1e+0"] {
            #expect(try JSONValue.parse(Data(token.utf8)).isExactlyOne)
        }
        for token in ["0", "-1", "99", "1e1000", "1.000000000000000000000000000000000000000001"] {
            #expect(try !JSONValue.parse(Data(token.utf8)).isExactlyOne)
        }
    }

    @Test func excessiveNestingIsRejectedSafely() {
        let source = String(repeating: "[", count: 300) + "0" + String(repeating: "]", count: 300)
        #expect(throws: (any Error).self) { _ = try JSONValue.parse(Data(source.utf8)) }
    }
}
