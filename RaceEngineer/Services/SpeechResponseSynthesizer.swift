import AVFoundation
import Foundation
import Observation

@MainActor
@Observable
public final class SpeechResponseSynthesizer: NSObject, AVSpeechSynthesizerDelegate {
    public private(set) var isSpeaking = false
    public private(set) var isPaused = false
    public private(set) var lastError: String?

    private let synthesizer = AVSpeechSynthesizer()
    private var activeUtterance: AVSpeechUtterance?

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    public func speak(_ text: String) {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            lastError = "There is no response to speak."
            return
        }

        stop()
        lastError = nil

        let spokenText = Self.scrubMarkup(from: trimmedText)
        guard !spokenText.isEmpty else {
            lastError = "There is no speakable response."
            return
        }

        let utterance = AVSpeechUtterance(string: spokenText)
        // Leaving voice unset preserves the voice and language selected in iOS Settings.
        if AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode()) == nil {
            utterance.voice = Self.bestInstalledVoice()
        }
        utterance.rate = 0.48
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0
        activeUtterance = utterance
        synthesizer.speak(utterance)
        isSpeaking = true
        isPaused = false
    }

    public func pause() {
        guard isSpeaking else { return }
        isPaused = synthesizer.pauseSpeaking(at: .immediate)
    }

    public func resume() {
        guard isPaused else { return }
        isPaused = !synthesizer.continueSpeaking()
    }

    public func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        activeUtterance = nil
        isSpeaking = false
        isPaused = false
    }

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard self?.activeUtterance === utterance else { return }
            self?.isSpeaking = false
            self?.isPaused = false
        }
    }

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard self?.activeUtterance === utterance else { return }
            self?.isSpeaking = false
            self?.isPaused = false
        }
    }

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard self?.activeUtterance === utterance else { return }
            self?.isSpeaking = true
            self?.isPaused = false
        }
    }

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard self?.activeUtterance === utterance else { return }
            self?.isSpeaking = true
            self?.isPaused = true
        }
    }

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard self?.activeUtterance === utterance else { return }
            self?.isSpeaking = true
            self?.isPaused = false
        }
    }

    private static func bestInstalledVoice() -> AVSpeechSynthesisVoice? {
        let requestedLanguage = AVSpeechSynthesisVoice.currentLanguageCode()
        let locale = Locale(identifier: requestedLanguage)
        let languageCode = locale.language.languageCode?.identifier ?? "en"
        let regionCode = locale.region?.identifier
        let voices = AVSpeechSynthesisVoice.speechVoices()
        let normalizedLanguageCode = languageCode.lowercased()
        let normalizedRegionCode = regionCode?.lowercased()
        let regionalVoices = voices.filter { voice in
            let components = voice.language.replacingOccurrences(of: "_", with: "-").split(separator: "-")
            return components.count > 1 &&
                components[0].lowercased() == normalizedLanguageCode &&
                components[1].lowercased() == normalizedRegionCode
        }
        let languageVoices = voices.filter { voice in
            let language = voice.language.replacingOccurrences(of: "_", with: "-")
            return language.split(separator: "-").first?.lowercased() == normalizedLanguageCode
        }
        let preferredVoices = regionalVoices.isEmpty ? languageVoices : regionalVoices

        return preferredVoices
            .sorted {
                let leftQuality = voiceQualityRank($0.quality)
                let rightQuality = voiceQualityRank($1.quality)
                if leftQuality != rightQuality { return leftQuality > rightQuality }
                return $0.identifier < $1.identifier
            }
            .first
            ?? voices.sorted {
                let leftQuality = voiceQualityRank($0.quality)
                let rightQuality = voiceQualityRank($1.quality)
                if leftQuality != rightQuality { return leftQuality > rightQuality }
                return $0.identifier < $1.identifier
            }.first
            ?? AVSpeechSynthesisVoice.speechVoices().sorted {
                let leftQuality = voiceQualityRank($0.quality)
                let rightQuality = voiceQualityRank($1.quality)
                if leftQuality != rightQuality { return leftQuality > rightQuality }
                return $0.identifier < $1.identifier
            }.first
    }

    private static func voiceQualityRank(_ quality: AVSpeechSynthesisVoiceQuality) -> Int {
        switch quality {
        case .premium: return 2
        case .enhanced: return 1
        default: return 0
        }
    }

    private static func scrubMarkup(from text: String) -> String {
        var result = text
        result = result.replacingOccurrences(of: "```[\\s\\S]*?```", with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: "!\\[([^\\]]*)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: "#{1,6}\\s*", with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: "(?:\\*\\*|__|\\*|_|~~)", with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: "^\\s*[-+>]\\s+", with: "", options: [.regularExpression, .anchored])
        result = result.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
