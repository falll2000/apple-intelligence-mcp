import Foundation
import FoundationModels

// MARK: - @Generable structured output types (module-level definitions for guided generation)

@Generable
struct StructuredList: Codable {
    @Guide(description: "The list of extracted or generated items") var items: [String]
}

@Generable
struct ClassificationOutput: Codable {
    @Guide(description: "The classification label or category") var label: String
    @Guide(description: "Confidence level: high, medium, or low") var confidence: String
    @Guide(description: "Brief reasoning for this classification") var reasoning: String
}

@Generable
struct SummaryOutput: Codable {
    @Guide(description: "A concise title for the content") var title: String
    @Guide(description: "A one-paragraph summary") var summary: String
    @Guide(description: "Three to five key points") var keyPoints: [String]
}

@Generable
struct ExtractionOutput: Codable {
    @Guide(description: "Extracted key-value pairs formatted as 'key: value' strings") var pairs: [String]
}

@Generable
struct QAOutput: Codable {
    @Guide(description: "The direct answer to the question") var answer: String
    @Guide(description: "Supporting evidence or reasoning for the answer") var evidence: String
}

// MARK: - Foundation Models (local LLM)

actor GenerateHandler {
    func modelInfo() -> FoundationModelInfo {
        FoundationModelProvider.modelInfo()
    }

    func generate(
        prompt: String,
        systemPrompt: String?,
        imagePaths: [String] = [],
        enableVisionTools: Bool = false
    ) async throws -> String {
        try await FoundationModelProvider.respondText(
            prompt: prompt,
            systemPrompt: systemPrompt,
            imagePaths: imagePaths,
            enableVisionTools: enableVisionTools
        )
    }

    // ── Structured generation: have the LLM output JSON objects directly ──
    // Supported schemas: list / classify / summarize / extract / qa
    func generateStructured(
        prompt: String,
        schema: String,
        systemPrompt: String?,
        imagePaths: [String] = [],
        enableVisionTools: Bool = false
    ) async throws -> String {
        switch schema {
        case "list":
            return try await FoundationModelProvider.respondStructured(
                prompt: prompt,
                generating: StructuredList.self,
                systemPrompt: systemPrompt,
                imagePaths: imagePaths,
                enableVisionTools: enableVisionTools
            )
        case "classify":
            return try await FoundationModelProvider.respondStructured(
                prompt: prompt,
                generating: ClassificationOutput.self,
                systemPrompt: systemPrompt,
                imagePaths: imagePaths,
                enableVisionTools: enableVisionTools
            )
        case "summarize":
            return try await FoundationModelProvider.respondStructured(
                prompt: prompt,
                generating: SummaryOutput.self,
                systemPrompt: systemPrompt,
                imagePaths: imagePaths,
                enableVisionTools: enableVisionTools
            )
        case "extract":
            return try await FoundationModelProvider.respondStructured(
                prompt: prompt,
                generating: ExtractionOutput.self,
                systemPrompt: systemPrompt,
                imagePaths: imagePaths,
                enableVisionTools: enableVisionTools
            )
        case "qa":
            return try await FoundationModelProvider.respondStructured(
                prompt: prompt,
                generating: QAOutput.self,
                systemPrompt: systemPrompt,
                imagePaths: imagePaths,
                enableVisionTools: enableVisionTools
            )
        default:
            throw HandlerError.invalidInput("Unknown schema: \(schema). Supported schemas: list, classify, summarize, extract, qa")
        }
    }
}
