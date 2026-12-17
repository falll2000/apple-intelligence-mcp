import Foundation
import XCTest
@testable import AppleIntelCore

final class TranscriptionTests: XCTestCase {
    func testNestedSegmentIPCRoundTrip() throws {
        let result = TranscriptionResult(text: "測試！", segments: [
            TranscriptionSegment(id: 0, text: "測試", timestamp: 0.125, duration: 0.375),
            TranscriptionSegment(id: 1, text: "！", timestamp: 0.5, duration: 0.0)
        ])
        let response = IPCResponse.ok(id: "segments", result: result.ipcResult(includeSegments: true))
        let data = try JSONEncoder().encode(response)
        let decoded = try JSONDecoder().decode(IPCResponse.self, from: data)
        XCTAssertEqual(decoded.id, "segments")
        XCTAssertTrue(decoded.success)
        XCTAssertEqual(decoded.result?["text"]?.stringValue, "測試！")
        guard case .array(let segments) = decoded.result?["segments"],
              case .object(let first) = segments.first,
              case .object(let second) = segments.last else {
            return XCTFail("Expected nested segment objects")
        }
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(first["id"]?.intValue, 0)
        XCTAssertEqual(first["text"]?.stringValue, "測試")
        XCTAssertEqual(first["timestamp"]?.doubleValue, 0.125)
        XCTAssertEqual(first["duration"]?.doubleValue, 0.375)
        XCTAssertEqual(second["id"]?.intValue, 1)
        XCTAssertEqual(second["duration"]?.doubleValue, 0)
        let reencoded = try JSONEncoder().encode(decoded)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: data) as? NSDictionary,
                       try JSONSerialization.jsonObject(with: reencoded) as? NSDictionary)
    }

    func testLegacyAndEmptySegments() throws {
        let result = TranscriptionResult(text: "  unchanged\n", segments: [])
        let legacy = result.ipcResult(includeSegments: false)
        XCTAssertEqual(legacy.count, 1)
        XCTAssertEqual(legacy["text"]?.stringValue, "  unchanged\n")
        XCTAssertNil(legacy["segments"])
        guard case .array(let segments) = result.ipcResult(includeSegments: true)["segments"] else {
            return XCTFail("Expected empty array")
        }
        XCTAssertTrue(segments.isEmpty)
    }

    func testScalarAndNestedRequestCompatibility() throws {
        let json = #"{"id":"request","tool":"transcribe_audio","params":{"include_segments":true,"string":"text","int":7,"double":0.125,"null":null,"nested":{"list":[false,{},[]]}}}"#
        let request = try JSONDecoder().decode(IPCRequest.self, from: Data(json.utf8))
        XCTAssertEqual(request.params["include_segments"]?.boolValue, true)
        XCTAssertEqual(request.params["string"]?.stringValue, "text")
        XCTAssertEqual(request.params["int"]?.intValue, 7)
        XCTAssertEqual(request.params["double"]?.doubleValue, 0.125)
        guard case .null = request.params["null"] else { return XCTFail("Expected null") }
        let encoded = try JSONEncoder().encode(request)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary,
                       try JSONSerialization.jsonObject(with: encoded) as? NSDictionary)
    }
}
