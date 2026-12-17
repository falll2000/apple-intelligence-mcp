import Foundation
import AVFoundation
import CoreMedia
#if canImport(MusicUnderstanding)
import MusicUnderstanding
#endif

// MARK: - Music Understanding (macOS 27+)

struct MusicUnderstandingHandler: Sendable {

    static func validateAudioPath(_ path: String) throws -> URL {
        guard path.hasPrefix("/"), !path.hasSuffix("/") else {
            throw HandlerError.invalidInput("audio_path must be an absolute file path")
        }
        let url = URL(fileURLWithPath: path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
            throw HandlerError.invalidInput("Audio file not found: \(path)")
        }
        return url
    }

    static func finiteRounded(_ value: Double, places: Int) -> Double? {
        guard value.isFinite else { return nil }
        let factor = pow(10.0, Double(places))
        return (value * factor).rounded() / factor
    }

    static func rangeObject(startSeconds: Double, durationSeconds: Double) -> JSONValue? {
        guard let start = finiteRounded(startSeconds, places: 3),
              let duration = finiteRounded(durationSeconds, places: 3) else {
            return nil
        }
        return .object([
            "start": .double(start),
            "duration": .double(duration),
        ])
    }

    func analyzeMusic(audioPath: String) async throws -> [String: JSONValue] {
        let url = try Self.validateAudioPath(audioPath)

        #if canImport(MusicUnderstanding)
        if #available(macOS 27.0, *) {
            let asset = AVURLAsset(url: url)
            let session = try await MusicUnderstandingSession(asset: asset)
            let result = try await session.analyze()
            return Self.formatResult(result)
        }
        #endif

        throw HandlerError.unavailable("analyze_music requires macOS 27 or later (built with Xcode 27+).")
    }

    #if canImport(MusicUnderstanding)
    @available(macOS 27.0, *)
    private static func formatResult(_ result: MusicUnderstandingSession.SessionResult) -> [String: JSONValue] {
        var payload: [String: JSONValue] = [:]

        if let rhythm = result.rhythm {
            if let bpm = rhythm.beatsPerMinute, let rounded = finiteRounded(Double(bpm), places: 2) {
                payload["bpm"] = .double(rounded)
            }
            payload["beat_count"] = .int(rhythm.beats.count)
            payload["bar_count"] = .int(rhythm.bars.count)
        }

        if let pace = result.pace {
            let ranges = pace.ranges.compactMap { item -> JSONValue? in
                guard let start = finiteRounded(item.range.start.seconds, places: 3),
                      let duration = finiteRounded(item.range.duration.seconds, places: 3),
                      let bpm = finiteRounded(item.value, places: 2) else {
                    return nil
                }
                return .object([
                    "start": .double(start),
                    "duration": .double(duration),
                    "bpm": .double(bpm),
                ])
            }
            payload["pace_ranges"] = .array(ranges)
            if payload["bpm"] == nil,
               let firstBPM = pace.ranges.first?.value,
               let rounded = finiteRounded(firstBPM, places: 2) {
                payload["bpm"] = .double(rounded)
            }
        }

        if let key = result.key {
            let ranges = key.ranges.compactMap { item -> JSONValue? in
                guard let start = finiteRounded(item.range.start.seconds, places: 3),
                      let duration = finiteRounded(item.range.duration.seconds, places: 3) else {
                    return nil
                }
                return .object([
                    "start": .double(start),
                    "duration": .double(duration),
                    "tonic": .string(item.value.tonic.rawValue),
                    "mode": .string(item.value.mode.rawValue),
                ])
            }
            payload["key_ranges"] = .array(ranges)
            if let primary = key.ranges.first?.value {
                payload["key"] = .string("\(primary.tonic.rawValue) \(primary.mode.rawValue)")
            }
        }

        if let loudness = result.loudness {
            if let integrated = finiteRounded(Double(loudness.integrated.value), places: 2) {
                payload["loudness_integrated_lufs"] = .double(integrated)
            }
            if let peak = finiteRounded(Double(loudness.peak.value), places: 2) {
                payload["loudness_peak_lufs"] = .double(peak)
            }
        }

        if let structure = result.structure {
            payload["structure_sections"] = .array(structure.sections.compactMap {
                rangeObject(startSeconds: $0.start.seconds, durationSeconds: $0.duration.seconds)
            })
            payload["segment_count"] = .int(structure.segments.count)
            payload["phrase_count"] = .int(structure.phrases.count)
        }

        if let instruments = result.instrumentActivity {
            var instrumentMap: [String: JSONValue] = [:]
            for (instrument, ranges) in instruments.ranges {
                instrumentMap[instrument.rawValue] = .array(ranges.compactMap {
                    rangeObject(startSeconds: $0.start.seconds, durationSeconds: $0.duration.seconds)
                })
            }
            payload["instruments"] = .object(instrumentMap)
        }

        return payload
    }
    #endif
}
