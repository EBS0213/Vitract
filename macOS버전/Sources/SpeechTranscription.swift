import AVFoundation
import CoreMedia
import Foundation
import Speech

struct SpeechLanguage: Identifiable {
    let id: String
    let label: String
}

let speechLanguages = [
    SpeechLanguage(id: "ko-KR", label: "한국어"),
    SpeechLanguage(id: "en-US", label: "영어"),
    SpeechLanguage(id: "ja-JP", label: "일본어"),
    SpeechLanguage(id: "zh-CN", label: "중국어(간체)"),
]

enum SpeechProgress: Sendable {
    case installingModel
    case recognizing(Double)
}

/// The same mono audio at normal speed and stretched to `slowRate` (pitch preserved).
struct SpeechAudio: Sendable {
    static let slowRate = 0.5
    let normal: URL
    let slow: URL
}

/// (audio, BCP-47 language, progress) -> recognized phrases in spoken order.
typealias SpeechRecognizer = @Sendable (SpeechAudio, String, @escaping @Sendable (SpeechProgress) -> Void) async throws -> [String]

/// On-device recognition. Audio never leaves the Mac; macOS may download a language model once.
@Sendable
func recognizeSpeechOnDevice(audio: SpeechAudio, language: String,
                             onProgress: @escaping @Sendable (SpeechProgress) -> Void) async throws -> [String] {
    guard #available(macOS 26.0, *) else {
        throw DownloadFailure.message("음성 인식은 macOS 26 이상에서 사용할 수 있습니다.")
    }
    return try await transcribe(audio: audio, language: language, onProgress: onProgress)
}

/// The recognizer closes a phrase at each pause. Without pauses it returns one long phrase and
/// silently drops most of its words, so phrases beyond this length are recognized again.
let longestReliablePhrase = 15.0

/// Length of the next piece: at most `longest` samples, cut at the quietest point of its last 40%.
func quietCut(_ samples: UnsafeBufferPointer<Int16>, longest: Int, window: Int) -> Int {
    guard samples.count > longest else { return samples.count }
    var best = longest
    var lowest = Int64.max
    var start = longest * 6 / 10
    while start + window <= longest {
        var energy: Int64 = 0
        for index in start..<(start + window) { energy += Int64(samples[index]) * Int64(samples[index]) }
        if energy < lowest { lowest = energy; best = start + window / 2 }
        start += max(1, window / 4)
    }
    return best
}

private func spokenLength(_ text: String) -> Int { text.filter { $0.isLetter || $0.isNumber }.count }

@available(macOS 26.0, *)
private struct Phrase {
    let start: Double
    let end: Double
    let text: String
}

@available(macOS 26.0, *)
private func transcribe(audio: SpeechAudio, language: String,
                        onProgress: @escaping @Sendable (SpeechProgress) -> Void) async throws -> [String] {
    guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
        throw DownloadFailure.message("이 Mac에서는 선택한 언어의 음성 인식을 지원하지 않습니다. 다른 언어를 선택해 주세요.")
    }
    do {
        let probe = SpeechTranscriber(locale: locale, preset: .transcription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [probe]) {
            onProgress(.installingModel)
            try await request.downloadAndInstall()
        }
    } catch is CancellationError {
        throw CancellationError()
    } catch {
        throw DownloadFailure.message("음성 인식 언어 모델을 준비하지 못했습니다. 인터넷 연결을 확인한 뒤 다시 시도해 주세요. (\(error.localizedDescription))")
    }
    try Task.checkCancellation()

    do {
        let file = try AVAudioFile(forReading: audio.normal)
        let duration = Double(file.length) / file.processingFormat.sampleRate
        onProgress(.recognizing(0))
        let phrases = try await phrases(locale: locale, onPhrase: { end in
            if duration > 0, end.isFinite { onProgress(.recognizing(min(0.7, max(0, end / duration * 0.7)))) }
        }) { analyzer in
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        }
        var lines: [String] = []
        for phrase in phrases {
            try Task.checkCancellation()
            if phrase.end - phrase.start > longestReliablePhrase {
                let retried = try await recognizeWithoutPauses(audio.slow, locale: locale, from: phrase.start, to: phrase.end)
                lines += spokenLength(retried.joined()) > spokenLength(phrase.text) ? retried : [phrase.text]
            } else {
                lines.append(phrase.text)
            }
            if duration > 0 { onProgress(.recognizing(min(1, 0.7 + max(0, phrase.end / duration) * 0.3))) }
        }
        return lines.filter { spokenLength($0) > 0 }
    } catch {
        try Task.checkCancellation()
        if error is CancellationError { throw error }
        throw DownloadFailure.message("음성을 인식하지 못했습니다. 잠시 후 다시 시도해 주세요. (\(error.localizedDescription))")
    }
}

/// Re-reads one stretch from the slowed audio, forcing a phrase boundary at quiet points.
@available(macOS 26.0, *)
private func recognizeWithoutPauses(_ slow: URL, locale: Locale, from start: Double, to end: Double) async throws -> [String] {
    let file = try AVAudioFile(forReading: slow, commonFormat: .pcmFormatInt16, interleaved: true)
    let format = file.processingFormat
    let rate = format.sampleRate
    let last = min(file.length, AVAudioFramePosition(end / SpeechAudio.slowRate * rate))
    file.framePosition = min(last, AVAudioFramePosition(max(0, start) / SpeechAudio.slowRate * rate))
    let longest = Int(longestReliablePhrase * rate)
    return try await phrases(locale: locale, onPhrase: { _ in }) { analyzer in
        while file.framePosition < last {
            try Task.checkCancellation()
            let position = file.framePosition
            // One extra frame tells quietCut that audio continues past the longest piece.
            let wanted = AVAudioFrameCount(min(AVAudioFramePosition(longest + 1), last - position))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: wanted) else { break }
            try file.read(into: buffer, frameCount: wanted)
            guard buffer.frameLength > 0, let samples = buffer.int16ChannelData?[0] else { break }
            let cut = quietCut(UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)),
                               longest: longest, window: Int(rate / 5))
            buffer.frameLength = AVAudioFrameCount(cut)
            file.framePosition = position + AVAudioFramePosition(cut)
            let (input, continuation) = AsyncStream<AnalyzerInput>.makeStream()
            continuation.yield(AnalyzerInput(buffer: buffer))
            continuation.finish()
            if let time = try await analyzer.analyzeSequence(input) { try await analyzer.finalize(through: time) }
        }
        try await analyzer.finalizeAndFinishThroughEndOfInput()
    }.map(\.text)
}

/// Runs one analyzer over whatever `feed` supplies and collects its final phrases.
@available(macOS 26.0, *)
private func phrases(locale: Locale, onPhrase: @escaping @Sendable (Double) -> Void,
                     feed: (SpeechAnalyzer) async throws -> Void) async throws -> [Phrase] {
    let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    let collector = Task { () throws -> [Phrase] in
        var phrases: [Phrase] = []
        for try await result in transcriber.results {
            let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            let end = CMTimeGetSeconds(CMTimeRangeGetEnd(result.range))
            if !text.isEmpty { phrases.append(Phrase(start: CMTimeGetSeconds(result.range.start), end: end, text: text)) }
            onPhrase(end)
        }
        return phrases
    }
    return try await withTaskCancellationHandler {
        do {
            try await feed(analyzer)
            return try await collector.value
        } catch {
            collector.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    } onCancel: {
        collector.cancel()
        Task { await analyzer.cancelAndFinishNow() }
    }
}
