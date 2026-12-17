import Foundation
import XCTest
@testable import AppleIntelCore

final class MacOS27CapabilityTests: XCTestCase {
    func testJSONValueStringArrayDecoding() throws {
        let valid = JSONValue.array([.string("/a.png"), .string("/b.jpg")])
        XCTAssertEqual(valid.stringArrayValue, ["/a.png", "/b.jpg"])
        XCTAssertEqual(JSONValue.array([]).stringArrayValue, [])
        XCTAssertNil(JSONValue.array([.string("/a.png"), .int(1)]).stringArrayValue)
        XCTAssertNil(JSONValue.string("/a.png").stringArrayValue)
    }

    func testFoundationModelImageValidation() throws {
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent("fm-img-\(UUID().uuidString)")
        try files.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: dir) }

        let validImage = dir.appendingPathComponent("sample.png")
        let wrongExt = dir.appendingPathComponent("notes.txt")
        let badSymlink = dir.appendingPathComponent("disguised.png")
        let goodSymlink = dir.appendingPathComponent("alias.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: validImage)
        try Data("hello".utf8).write(to: wrongExt)
        try files.createSymbolicLink(at: badSymlink, withDestinationURL: wrongExt)
        try files.createSymbolicLink(at: goodSymlink, withDestinationURL: validImage)

        let resolvedValid = validImage.resolvingSymlinksInPath().path
        XCTAssertEqual(try FoundationModelProvider.validateImagePaths([validImage.path]).map(\.path), [resolvedValid])
        XCTAssertEqual(try FoundationModelProvider.validateImagePaths([goodSymlink.path]).map(\.path), [resolvedValid])

        for invalid in [
            ["relative.png"],
            [validImage.path + "/"],
            [wrongExt.path],
            [badSymlink.path],
            [dir.path],
            [dir.appendingPathComponent("missing.png").path],
            Array(repeating: validImage.path, count: FoundationModelProvider.maxImageAttachments + 1),
        ] {
            XCTAssertThrowsError(try FoundationModelProvider.validateImagePaths(invalid))
        }
    }

    func testModelInfoIPCShape() {
        let result = FoundationModelProvider.modelInfo().ipcResult()
        XCTAssertNotNil(result["available"]?.boolValue)
        XCTAssertNotNil(result["availability"]?.stringValue)
        XCTAssertNotNil(result["compiled_with_macos_27_sdk"]?.boolValue)
        XCTAssertNotNil(result["macos_27_runtime"]?.boolValue)
        XCTAssertNotNil(result["variant"]?.stringValue)
        XCTAssertNotNil(result["context_size"]?.intValue)
        guard case .object(let caps) = result["capabilities"] else {
            return XCTFail("Expected capabilities object")
        }
        XCTAssertNotNil(caps["vision"]?.boolValue)
        XCTAssertNotNil(caps["guided_generation"]?.boolValue)
        XCTAssertNotNil(caps["reasoning"]?.boolValue)
        XCTAssertNotNil(caps["tool_calling"]?.boolValue)
    }

    func testMusicAndMediaInputValidation() throws {
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent("m27-val-\(UUID().uuidString)")
        try files.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: dir) }

        let sampleAudio = dir.appendingPathComponent("sample.wav")
        let sampleImage = dir.appendingPathComponent("sample.png")
        try Data([0x52, 0x49, 0x46, 0x46]).write(to: sampleAudio)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: sampleImage)

        XCTAssertEqual(try MusicUnderstandingHandler.validateAudioPath(sampleAudio.path).path, sampleAudio.path)
        for badAudio in ["relative.wav", sampleAudio.path + "/", dir.path, dir.appendingPathComponent("missing.wav").path] {
            XCTAssertThrowsError(try MusicUnderstandingHandler.validateAudioPath(badAudio))
        }

        XCTAssertEqual(
            try MediaIntelligenceHandler.validateImagePaths([sampleImage.path]).map(\.path),
            [sampleImage.resolvingSymlinksInPath().path]
        )
        XCTAssertThrowsError(try MediaIntelligenceHandler.validateImagePaths([]))
        XCTAssertThrowsError(try MediaIntelligenceHandler.validateImagePaths(["relative.jpg"]))
        XCTAssertThrowsError(try MediaIntelligenceHandler.validateImagePaths([dir.path]))
        XCTAssertThrowsError(try MediaIntelligenceHandler.validateImagePaths([sampleAudio.path]))
        XCTAssertThrowsError(try MediaIntelligenceHandler.validateImagePaths(
            Array(repeating: sampleImage.path, count: MediaIntelligenceHandler.maxImages + 1)
        ))
    }

    func testNonFiniteValuesAreSanitizedAndEncoderNeverDropsResponse() throws {
        XCTAssertNil(MusicUnderstandingHandler.finiteRounded(-.infinity, places: 2))
        XCTAssertNil(MusicUnderstandingHandler.finiteRounded(.infinity, places: 2))
        XCTAssertNil(MusicUnderstandingHandler.finiteRounded(.nan, places: 2))
        XCTAssertEqual(MusicUnderstandingHandler.finiteRounded(-12.345, places: 2), -12.35)
        XCTAssertNil(MusicUnderstandingHandler.rangeObject(startSeconds: .nan, durationSeconds: 1.0))
        XCTAssertNil(MusicUnderstandingHandler.rangeObject(startSeconds: 0.0, durationSeconds: .infinity))
        XCTAssertNotNil(MusicUnderstandingHandler.rangeObject(startSeconds: 0.5, durationSeconds: 2.0))

        let broken = IPCResponse.ok(id: "silent-1", result: ["loudness_integrated_lufs": .double(-.infinity)])
        let encoded = CoreService.encodeIPCResponse(broken)
        let decoded = try JSONDecoder().decode(IPCResponse.self, from: Data(encoded.utf8))
        XCTAssertEqual(decoded.id, "silent-1")
        XCTAssertFalse(decoded.success)
        XCTAssertTrue(decoded.error?.contains("Failed to encode IPC response") == true)
    }

    func testSDKGuardMatchesActiveSDK() {
        let info = FoundationModelProvider.modelInfo()
        #if canImport(FoundationModels, _version: 2.0) && canImport(FoundationModelsCore)
        XCTAssertTrue(info.compiledWithMacOS27SDK)
        #else
        XCTAssertFalse(info.compiledWithMacOS27SDK)
        #endif
    }

    func testWorkingDirectoryRootRespectsEnvOverride() throws {
        let custom = MediaIntelligenceHandler.workingDirectoryRoot(
            environment: ["APPLE_INTEL_TMP_DIR": "/tmp/apple-intel-mcp-test"]
        )
        XCTAssertEqual(custom.path, "/tmp/apple-intel-mcp-test")

        let fallbackEmpty = MediaIntelligenceHandler.workingDirectoryRoot(environment: ["APPLE_INTEL_TMP_DIR": ""])
        XCTAssertEqual(fallbackEmpty, FileManager.default.temporaryDirectory)

        let fallbackRelative = MediaIntelligenceHandler.workingDirectoryRoot(environment: ["APPLE_INTEL_TMP_DIR": "relative/dir"])
        XCTAssertEqual(fallbackRelative, FileManager.default.temporaryDirectory)

        // Recreates a purged parent root directory cleanly with 0700 permissions.
        let files = FileManager.default
        let purgedRoot = files.temporaryDirectory.appendingPathComponent("purged-root-\(UUID().uuidString)")
        defer { try? files.removeItem(at: purgedRoot) }
        XCTAssertFalse(files.fileExists(atPath: purgedRoot.path))
        let workDir = try MediaIntelligenceHandler.prepareWorkingDirectory(in: purgedRoot)
        XCTAssertTrue(files.fileExists(atPath: purgedRoot.path))
        XCTAssertTrue(files.fileExists(atPath: workDir.path))
        let perms = (try files.attributesOfItem(atPath: purgedRoot.path)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(perms, 0o700)
    }

    func testPlainTextSessionDoesNotRequireVisionToolsOnAnySDK() throws {
        _ = try FoundationModelProvider.makeSession(instructions: "be concise", enableVisionTools: false)
    }

    func testGroupFacesReportsUnprocessedImagesAsNull() throws {
        let paths = ["/tmp/analyzed_zero.png", "/tmp/skipped.heic"]
        let urls = paths.map { URL(fileURLWithPath: $0) }
        let inputs = MediaIntelligenceHandler.deduplicateImageInputs(urls: urls, originalPaths: paths)

        // img_0 was analyzed with 0 faces; img_1 was never yielded by the analyzer.
        let result = MediaIntelligenceHandler.formatResult(
            inputs: inputs,
            originalPaths: paths,
            detectedCountsByAssetID: ["img_0": 0],
            entities: []
        )

        XCTAssertEqual(result["image_count"]?.intValue, 2)
        XCTAssertEqual(result["face_count"]?.intValue, 0)
        guard case .object(let facesPerImage) = result["faces_per_image"] else {
            return XCTFail("Expected faces_per_image object")
        }
        XCTAssertEqual(facesPerImage["/tmp/analyzed_zero.png"]?.intValue, 0)
        if case .null = facesPerImage["/tmp/skipped.heic"] {
            // expected
        } else {
            XCTFail("Expected skipped image to have null count in faces_per_image")
        }
        XCTAssertEqual(result["ungrouped_images"]?.stringArrayValue, ["/tmp/analyzed_zero.png", "/tmp/skipped.heic"])
    }

    func testGroupFacesPreservesAliasedPathsWithoutReanalyzing() throws {
        let paths = ["/tmp/a.png", "/tmp/b.png", "/tmp/link_to_a.png", "/tmp/a.png"]
        let resolvedURLs = [
            URL(fileURLWithPath: "/private/tmp/a.png"),
            URL(fileURLWithPath: "/private/tmp/b.png"),
            URL(fileURLWithPath: "/private/tmp/a.png"),
            URL(fileURLWithPath: "/private/tmp/a.png"),
        ]

        let inputs = MediaIntelligenceHandler.deduplicateImageInputs(urls: resolvedURLs, originalPaths: paths)
        XCTAssertEqual(inputs.count, 2)
        XCTAssertEqual(inputs[0].paths, ["/tmp/a.png", "/tmp/link_to_a.png"])
        XCTAssertEqual(inputs[1].paths, ["/tmp/b.png"])

        let result = MediaIntelligenceHandler.formatResult(
            inputs: inputs,
            originalPaths: paths,
            detectedCountsByAssetID: ["img_0": 1, "img_1": 0],
            entities: [
                MediaIntelligenceHandler.GroupedEntity(
                    rawID: "e1",
                    faces: [
                        MediaIntelligenceHandler.DetectedFace(
                            assetID: "img_0",
                            x: 0.1,
                            y: 0.2,
                            width: 0.3,
                            height: 0.4
                        )
                    ]
                )
            ]
        )

        XCTAssertEqual(result["image_count"]?.intValue, 3)
        XCTAssertEqual(result["entity_count"]?.intValue, 1)
        XCTAssertEqual(result["face_count"]?.intValue, 1)
        guard case .object(let facesPerImage) = result["faces_per_image"] else {
            return XCTFail("Expected faces_per_image object")
        }
        XCTAssertEqual(facesPerImage["/tmp/a.png"]?.intValue, 1)
        XCTAssertEqual(facesPerImage["/tmp/link_to_a.png"]?.intValue, 1)
        XCTAssertEqual(facesPerImage["/tmp/b.png"]?.intValue, 0)
        XCTAssertEqual(result["ungrouped_images"]?.stringArrayValue, ["/tmp/b.png"])

        guard case .array(let groups) = result["groups"],
              groups.count == 1,
              case .object(let group) = groups[0] else {
            return XCTFail("Expected a single group")
        }
        XCTAssertEqual(group["person_id"]?.stringValue, "person_1")
        XCTAssertEqual(group["face_count"]?.intValue, 1)
        XCTAssertEqual(group["image_paths"]?.stringArrayValue, ["/tmp/a.png", "/tmp/link_to_a.png"])
        guard case .array(let faces) = group["faces"] else {
            return XCTFail("Expected faces array")
        }
        let facePaths = faces.compactMap { face -> String? in
            if case .object(let obj) = face { return obj["image_path"]?.stringValue }
            return nil
        }
        XCTAssertEqual(facePaths, ["/tmp/a.png"])
    }

    func testImageValidationRejectsFIFO() throws {
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent("fifo-\(UUID().uuidString)")
        try files.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: dir) }

        let fifo = dir.appendingPathComponent("pipe.png")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        XCTAssertThrowsError(try FoundationModelProvider.validateImagePaths([fifo.path]))
    }

    func testDeduplicateMergesSameFileUnderDifferentPathText() throws {
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent("dedupe-\(UUID().uuidString)")
        try files.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: dir) }

        let original = dir.appendingPathComponent("IMG.png")
        let hardLink = dir.appendingPathComponent("other.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: original)
        try files.linkItem(at: original, to: hardLink)

        // A hard link has different path text but the same inode, like a case
        // variant on case-insensitive APFS.
        let paths = [original.path, hardLink.path]
        let inputs = MediaIntelligenceHandler.deduplicateImageInputs(
            urls: paths.map { URL(fileURLWithPath: $0) },
            originalPaths: paths
        )
        XCTAssertEqual(inputs.count, 1)
        XCTAssertEqual(inputs[0].paths, paths)
    }
}
