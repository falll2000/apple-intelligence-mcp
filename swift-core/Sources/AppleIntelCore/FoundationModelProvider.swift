import Foundation
import FoundationModels
#if canImport(FoundationModels, _version: 2.0) && canImport(FoundationModelsCore) && canImport(_Vision_FoundationModels)
import Vision
#endif

// MARK: - Foundation Models 26 / 27 provider layer
// Isolates macOS 27 SDK additions behind SDK import checks (canImport) and
// runtime (#available(macOS 27.0, *)) guards so the package builds cleanly on
// both macOS 26 SDK and macOS 27 SDK regardless of Swift compiler version.

enum FoundationModelGuardrails: Sendable {
    case standard
    case permissiveTransformations

    var systemModel: SystemLanguageModel {
        switch self {
        case .standard:
            return SystemLanguageModel.default
        case .permissiveTransformations:
            return SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
        }
    }
}

struct FoundationModelCapabilitiesInfo: Sendable {
    let vision: Bool
    let guidedGeneration: Bool
    let reasoning: Bool
    let toolCalling: Bool
}

struct FoundationModelInfo: Sendable {
    let available: Bool
    let availability: String
    let compiledWithMacOS27SDK: Bool
    let macOS27Runtime: Bool
    let variant: String
    let contextSize: Int
    let capabilities: FoundationModelCapabilitiesInfo

    func ipcResult() -> [String: JSONValue] {
        [
            "available": .bool(available),
            "availability": .string(availability),
            "compiled_with_macos_27_sdk": .bool(compiledWithMacOS27SDK),
            "macos_27_runtime": .bool(macOS27Runtime),
            "variant": .string(variant),
            "context_size": .int(contextSize),
            "capabilities": .object([
                "vision": .bool(capabilities.vision),
                "guided_generation": .bool(capabilities.guidedGeneration),
                "reasoning": .bool(capabilities.reasoning),
                "tool_calling": .bool(capabilities.toolCalling),
            ]),
        ]
    }
}

enum FoundationModelProvider {
    static let maxImageAttachments = 8
    static let maxImageFileBytes = 20 * 1024 * 1024
    static let supportedImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "webp", "tiff", "tif", "gif", "bmp",
    ]

    static func validateImagePaths(_ paths: [String], maxCount: Int = maxImageAttachments) throws -> [URL] {
        guard paths.count <= maxCount else {
            throw HandlerError.invalidInput("Too many images: maximum \(maxCount) per call")
        }
        let files = FileManager.default
        return try paths.map { rawPath in
            guard rawPath.hasPrefix("/"), !rawPath.hasSuffix("/") else {
                throw HandlerError.invalidInput("Image path must be an absolute file path: \(rawPath)")
            }
            let resolved = URL(fileURLWithPath: rawPath).resolvingSymlinksInPath()
            var isDir: ObjCBool = false
            guard files.fileExists(atPath: resolved.path, isDirectory: &isDir), !isDir.boolValue else {
                throw HandlerError.invalidInput("Image file not found: \(rawPath)")
            }
            let ext = resolved.pathExtension.lowercased()
            guard supportedImageExtensions.contains(ext) else {
                throw HandlerError.invalidInput("Unsupported image format '.\(ext)': \(rawPath)")
            }
            let attrs = try files.attributesOfItem(atPath: resolved.path)
            guard attrs[.type] as? FileAttributeType == .typeRegular else {
                throw HandlerError.invalidInput("Image path is not a regular file: \(rawPath)")
            }
            if let size = attrs[.size] as? NSNumber, size.intValue > maxImageFileBytes {
                throw HandlerError.invalidInput("Image exceeds \(maxImageFileBytes / (1024 * 1024)) MB limit: \(rawPath)")
            }
            return resolved
        }
    }

    static func modelInfo() -> FoundationModelInfo {
        let model = SystemLanguageModel.default
        let (isAvailable, availabilityLabel) = describeAvailability(model.availability)

        #if canImport(FoundationModels, _version: 2.0) && canImport(FoundationModelsCore)
        let compiledWith27 = true
        if #available(macOS 27.0, *) {
            let caps = model.capabilities
            return FoundationModelInfo(
                available: isAvailable,
                availability: availabilityLabel,
                compiledWithMacOS27SDK: compiledWith27,
                macOS27Runtime: true,
                variant: model.variant.displayName,
                contextSize: model.contextSize,
                capabilities: FoundationModelCapabilitiesInfo(
                    vision: caps.contains(.vision),
                    guidedGeneration: caps.contains(.guidedGeneration),
                    reasoning: caps.contains(.reasoning),
                    toolCalling: caps.contains(.toolCalling)
                )
            )
        }
        #else
        let compiledWith27 = false
        #endif

        return FoundationModelInfo(
            available: isAvailable,
            availability: availabilityLabel,
            compiledWithMacOS27SDK: compiledWith27,
            macOS27Runtime: false,
            variant: "SystemLanguageModel",
            contextSize: 4096,
            capabilities: FoundationModelCapabilitiesInfo(
                vision: false,
                guidedGeneration: true,
                reasoning: false,
                toolCalling: true
            )
        )
    }

    static func makeSession(
        instructions: String? = nil,
        guardrails: FoundationModelGuardrails = .standard,
        enableVisionTools: Bool = false
    ) throws -> LanguageModelSession {
        let model = guardrails.systemModel
        let cleanInstructions = (instructions?.isEmpty == false) ? instructions : nil

        if enableVisionTools {
            #if canImport(FoundationModels, _version: 2.0) && canImport(FoundationModelsCore) && canImport(_Vision_FoundationModels)
            if #available(macOS 27.0, *) {
                let tools: [any Tool] = [OCRTool(), BarcodeReaderTool()]
                if let cleanInstructions {
                    return LanguageModelSession(model: model, tools: tools, instructions: cleanInstructions)
                }
                return LanguageModelSession(model: model, tools: tools)
            }
            #endif
            throw HandlerError.unavailable("Vision tools require macOS 27 or later (built with Xcode 27+).")
        }

        if let cleanInstructions {
            return LanguageModelSession(model: model, instructions: cleanInstructions)
        }
        return LanguageModelSession(model: model)
    }

    static func respondText(
        prompt: String,
        systemPrompt: String?,
        imagePaths: [String] = [],
        enableVisionTools: Bool = false,
        guardrails: FoundationModelGuardrails = .standard
    ) async throws -> String {
        if imagePaths.isEmpty {
            let session = try makeSession(
                instructions: systemPrompt,
                guardrails: guardrails,
                enableVisionTools: false
            )
            let response = try await session.respond(to: prompt)
            return response.content
        }

        let urls = try validateImagePaths(imagePaths)
        #if canImport(FoundationModels, _version: 2.0) && canImport(FoundationModelsCore)
        if #available(macOS 27.0, *) {
            let session = try makeSession(
                instructions: systemPrompt,
                guardrails: guardrails,
                enableVisionTools: enableVisionTools
            )
            let builtPrompt = makeMultimodalPrompt(text: prompt, urls: urls, includeLabelsHint: enableVisionTools)
            let response = try await session.respond(to: builtPrompt)
            return response.content
        }
        #endif
        throw HandlerError.unavailable("Multimodal image inputs require macOS 27 or later (built with Xcode 27+).")
    }

    static func respondStructured<Content: Generable & Encodable>(
        prompt: String,
        generating type: Content.Type,
        systemPrompt: String?,
        imagePaths: [String] = [],
        enableVisionTools: Bool = false,
        guardrails: FoundationModelGuardrails = .standard
    ) async throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        if imagePaths.isEmpty {
            let session = try makeSession(
                instructions: systemPrompt,
                guardrails: guardrails,
                enableVisionTools: false
            )
            let response = try await session.respond(to: prompt, generating: type)
            return String(data: try encoder.encode(response.content), encoding: .utf8) ?? "{}"
        }

        let urls = try validateImagePaths(imagePaths)
        #if canImport(FoundationModels, _version: 2.0) && canImport(FoundationModelsCore)
        if #available(macOS 27.0, *) {
            let session = try makeSession(
                instructions: systemPrompt,
                guardrails: guardrails,
                enableVisionTools: enableVisionTools
            )
            let builtPrompt = makeMultimodalPrompt(text: prompt, urls: urls, includeLabelsHint: enableVisionTools)
            let response = try await session.respond(to: builtPrompt, generating: type)
            return String(data: try encoder.encode(response.content), encoding: .utf8) ?? "{}"
        }
        #endif
        throw HandlerError.unavailable("Multimodal image inputs require macOS 27 or later (built with Xcode 27+).")
    }

    #if canImport(FoundationModels, _version: 2.0) && canImport(FoundationModelsCore)
    @available(macOS 27.0, *)
    private static func makeMultimodalPrompt(
        text: String,
        urls: [URL],
        includeLabelsHint: Bool
    ) -> Prompt {
        let labels = urls.indices.map { "image_\($0 + 1)" }
        let effectiveText: String
        if includeLabelsHint {
            effectiveText = "\(text)\n\nAttached image labels: \(labels.joined(separator: ", "))."
        } else {
            effectiveText = text
        }
        let attachments = urls.enumerated().map { index, url in
            Attachment(imageURL: url).label(labels[index])
        }
        return Prompt {
            effectiveText
            attachments
        }
    }
    #endif

    private static func describeAvailability(
        _ availability: SystemLanguageModel.Availability
    ) -> (Bool, String) {
        switch availability {
        case .available:
            return (true, "available")
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return (false, "device_not_eligible")
            case .appleIntelligenceNotEnabled:
                return (false, "apple_intelligence_not_enabled")
            case .modelNotReady:
                return (false, "model_not_ready")
            @unknown default:
                return (false, "unavailable")
            }
        }
    }
}
