import Foundation
import XCTest
@testable import AppleIntelCore

final class SpeechOutputTests: XCTestCase {
    func testRejectsUnsafeDestinationsWithoutChangingThem() throws {
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        try files.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: dir) }
        let original = dir.appendingPathComponent("original.wav")
        let link = dir.appendingPathComponent("link.wav")
        let dangling = dir.appendingPathComponent("dangling.wav")
        try Data([1, 2]).write(to: original)
        try files.createSymbolicLink(at: link, withDestinationURL: original)
        try files.createSymbolicLink(atPath: dangling.path, withDestinationPath: "missing.wav")
        for path in ["relative.wav", "/tmp/example.txt", dir.path, original.path, original.path + "/", link.path, dangling.path] {
            XCTAssertThrowsError(try SpeechSynthHandler.outputURL(for: path))
        }
        XCTAssertEqual(try Data(contentsOf: original), Data([1, 2]))
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: dangling.path), "missing.wav")
        let newPath = dir.appendingPathComponent("new.wav").path
        XCTAssertEqual(try SpeechSynthHandler.outputURL(for: newPath).path, newPath)
        XCTAssertEqual(try SpeechSynthHandler.outputURL(for: nil).pathExtension, "wav")
    }
}
