import Foundation
import Speech

// MARK: - Speech transcription

struct TranscriptionSegment: Sendable {
    let id: Int
    let text: String
    let timestamp: Double
    let duration: Double
}

struct TranscriptionResult: Sendable {
    let text: String
    let segments: [TranscriptionSegment]

    func ipcResult(includeSegments: Bool) -> [String: JSONValue] {
        var result: [String: JSONValue] = ["text": .string(text)]
        if includeSegments {
            result["segments"] = .array(segments.map {
                .object(["id": .int($0.id), "text": .string($0.text),
                         "timestamp": .double($0.timestamp), "duration": .double($0.duration)])
            })
        }
        return result
    }
}

struct TranscribeHandler: Sendable {

    func transcribe(audioPath: String, language: String = "zh-TW") async throws -> TranscriptionResult {
        let audioURL = URL(fileURLWithPath: audioPath)

        // Request speech recognition authorization.
        let status = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status)
            }
        }

        guard status == .authorized else {
            throw HandlerError.permissionDenied("Speech recognition requires user authorization. Enable it in System Settings.")
        }

        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
              recognizer.isAvailable else {
            throw HandlerError.unavailable("Speech recognition is not available for language \(language)")
        }

        guard recognizer.supportsOnDeviceRecognition else {
            throw HandlerError.unavailable("On-device speech recognition is unavailable for \(language)")
        }
        let request = SFSpeechURLRecognitionRequest(url: audioURL)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.taskHint = .dictation

        // SFSpeechRecognizer can invoke this callback more than once (a final result
        // followed by an error, or an error after cancellation). Guard the continuation
        // so a second resume does not trap and kill the whole Core Service process.
        return try await withCheckedThrowingContinuation { continuation in
            let resumer = ContinuationResumer(continuation)
            recognizer.recognitionTask(with: request) { result, error in
                if let error = error {
                    resumer.resume(throwing: error)
                    return
                }
                if let result = result, result.isFinal {
                    let best = result.bestTranscription
                    let segments = best.segments.enumerated().map { index, segment in
                        TranscriptionSegment(id: index, text: segment.substring,
                                             timestamp: segment.timestamp, duration: segment.duration)
                    }
                    resumer.resume(returning: TranscriptionResult(text: best.formattedString, segments: segments))
                }
            }
        }
    }
}
