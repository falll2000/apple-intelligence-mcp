import Foundation
#if canImport(MediaIntelligence)
import MediaIntelligence
#endif

// MARK: - Media Intelligence face grouping (macOS 27+)

struct MediaIntelligenceHandler: Sendable {
    static let maxImages = 25

    static func workingDirectoryRoot(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let configured = environment["APPLE_INTEL_TMP_DIR"],
           configured.hasPrefix("/"),
           !configured.hasSuffix("/") {
            return URL(fileURLWithPath: configured)
        }
        return FileManager.default.temporaryDirectory
    }

    static func prepareWorkingDirectory(in root: URL) throws -> URL {
        let files = FileManager.default
        var isDir: ObjCBool = false
        if files.fileExists(atPath: root.path, isDirectory: &isDir) {
            guard isDir.boolValue else {
                throw HandlerError.invalidInput("Working directory root is not a directory: \(root.path)")
            }
        } else {
            try files.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let workDir = root.appendingPathComponent("face-group-\(UUID().uuidString)")
        try files.createDirectory(at: workDir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return workDir
    }

    static func validateImagePaths(_ paths: [String]) throws -> [URL] {
        guard !paths.isEmpty else {
            throw HandlerError.invalidInput("image_paths must contain at least one absolute image path")
        }
        return try FoundationModelProvider.validateImagePaths(paths, maxCount: maxImages)
    }

    struct DeduplicatedInput: Equatable, Sendable {
        let url: URL
        let paths: [String]
    }

    struct DetectedFace: Equatable, Sendable {
        let assetID: String
        let x: Double
        let y: Double
        let width: Double
        let height: Double
    }

    struct GroupedEntity: Equatable, Sendable {
        let rawID: String
        let faces: [DetectedFace]
    }

    static func deduplicateImageInputs(
        urls: [URL],
        originalPaths: [String]
    ) -> [DeduplicatedInput] {
        var indexByCanonical: [String: Int] = [:]
        var result: [DeduplicatedInput] = []
        for (url, path) in zip(urls, originalPaths) {
            // Key on device + inode so case variants (case-insensitive APFS) and
            // hard links count as one file; fall back to the path if stat fails.
            let key: String
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let device = attrs[.systemNumber] as? NSNumber,
               let inode = attrs[.systemFileNumber] as? NSNumber {
                key = "\(device):\(inode)"
            } else {
                key = url.standardizedFileURL.path
            }
            if let existingIdx = indexByCanonical[key] {
                if !result[existingIdx].paths.contains(path) {
                    result[existingIdx] = DeduplicatedInput(
                        url: result[existingIdx].url,
                        paths: result[existingIdx].paths + [path]
                    )
                }
            } else {
                indexByCanonical[key] = result.count
                result.append(DeduplicatedInput(url: url, paths: [path]))
            }
        }
        return result
    }

    static func formatResult(
        inputs: [DeduplicatedInput],
        originalPaths: [String],
        detectedCountsByAssetID: [String: Int],
        entities: [GroupedEntity]
    ) -> [String: JSONValue] {
        var seenOriginal = Set<String>()
        let uniqueOriginalPaths = originalPaths.filter { seenOriginal.insert($0).inserted }

        var idToPaths: [String: [String]] = [:]
        var totalDetectedFaces = 0
        var facesPerImage: [String: JSONValue] = Dictionary(
            uniqueOriginalPaths.map { ($0, .null) },
            uniquingKeysWith: { first, _ in first }
        )

        for (idx, input) in inputs.enumerated() {
            let assetID = "img_\(idx)"
            idToPaths[assetID] = input.paths
            if let count = detectedCountsByAssetID[assetID] {
                totalDetectedFaces += count
                for path in input.paths {
                    facesPerImage[path] = .int(count)
                }
            }
        }

        struct FormattedGroup {
            let rawID: String
            let faceValues: [JSONValue]
            let orderedPaths: [JSONValue]
        }

        var matchedPaths = Set<String>()
        var formattedGroups: [FormattedGroup] = entities.map { entity in
            var seen = Set<String>()
            var orderedPaths: [JSONValue] = []
            var faceValues: [JSONValue] = []
            for face in entity.faces {
                let paths = idToPaths[face.assetID] ?? [face.assetID]
                for path in paths {
                    matchedPaths.insert(path)
                    if seen.insert(path).inserted {
                        orderedPaths.append(.string(path))
                    }
                }
                // One entry per real face; aliases are listed in image_paths only.
                faceValues.append(.object([
                    "image_path": .string(paths[0]),
                    "x": .double(round3(face.x)),
                    "y": .double(round3(face.y)),
                    "width": .double(round3(face.width)),
                    "height": .double(round3(face.height)),
                ]))
            }
            return FormattedGroup(rawID: entity.rawID, faceValues: faceValues, orderedPaths: orderedPaths)
        }

        formattedGroups.sort { lhs, rhs in
            if lhs.faceValues.count != rhs.faceValues.count {
                return lhs.faceValues.count > rhs.faceValues.count
            }
            return lhs.rawID < rhs.rawID
        }

        let groupValues: [JSONValue] = formattedGroups.enumerated().map { index, entry in
            .object([
                "person_id": .string("person_\(index + 1)"),
                "face_count": .int(entry.faceValues.count),
                "image_paths": .array(entry.orderedPaths),
                "faces": .array(entry.faceValues),
            ])
        }

        let ungrouped = uniqueOriginalPaths.filter { !matchedPaths.contains($0) }.map { JSONValue.string($0) }

        return [
            "image_count": .int(uniqueOriginalPaths.count),
            "entity_count": .int(formattedGroups.count),
            "face_count": .int(totalDetectedFaces),
            "faces_per_image": .object(facesPerImage),
            "groups": .array(groupValues),
            "ungrouped_images": .array(ungrouped),
        ]
    }

    func groupFaces(imagePaths: [String]) async throws -> [String: JSONValue] {
        let urls = try Self.validateImagePaths(imagePaths)
        let inputs = Self.deduplicateImageInputs(urls: urls, originalPaths: imagePaths)

        #if canImport(MediaIntelligence)
        if #available(macOS 27.0, *) {
            return try await runFaceGrouping(inputs: inputs, originalPaths: imagePaths)
        }
        #endif

        throw HandlerError.unavailable("group_faces requires macOS 27 or later (built with Xcode 27+).")
    }

    #if canImport(MediaIntelligence)
    @available(macOS 27.0, *)
    private func runFaceGrouping(inputs: [DeduplicatedInput], originalPaths: [String]) async throws -> [String: JSONValue] {
        let files = FileManager.default
        let workDir = try Self.prepareWorkingDirectory(in: Self.workingDirectoryRoot())
        defer { try? files.removeItem(at: workDir) }

        do {
            let analyzer = try FaceGroupAnalyzer(workingDirectory: workDir)
            let assets: [MediaIntelligenceImageAsset] = inputs.enumerated().map { idx, input in
                MediaIntelligenceImageAsset(id: .init("img_\(idx)"), kind: .url(input.url))
            }

            var detectedCountsByAssetID: [String: Int] = [:]
            for try await (assetID, faces) in try await analyzer.insertOrUpdateAssets(assets) {
                detectedCountsByAssetID[assetID.rawValue] = faces.count
            }

            try await analyzer.update()

            var entities: [GroupedEntity] = []
            for try await (entityID, faces) in analyzer.allFacesByEntityID {
                let detected = faces.map { face in
                    let b = face.bounds
                    return DetectedFace(
                        assetID: face.assetID.rawValue,
                        x: Double(b.origin.x),
                        y: Double(b.origin.y),
                        width: Double(b.size.width),
                        height: Double(b.size.height)
                    )
                }
                entities.append(GroupedEntity(rawID: entityID.rawValue, faces: detected))
            }

            try? await FaceGroupAnalyzer.purge(workingDirectory: workDir)
            return Self.formatResult(
                inputs: inputs,
                originalPaths: originalPaths,
                detectedCountsByAssetID: detectedCountsByAssetID,
                entities: entities
            )
        } catch {
            try? await FaceGroupAnalyzer.purge(workingDirectory: workDir)
            throw error
        }
    }
    #endif

    private static func round3(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return (value * 1000).rounded() / 1000
    }
}
