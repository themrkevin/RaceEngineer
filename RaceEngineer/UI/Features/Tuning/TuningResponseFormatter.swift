import CarPerformanceTuningKit
import Foundation

public struct TuningResponseFormatter: Sendable {
    public init() {}

    public func summary(for response: TuningResponse) -> String {
        if !response.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return response.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard let recommendation = response.recommendations.first else {
            return "Tell me what the car is doing and I will suggest a setup change to test."
        }

        let recommendationCount = response.recommendations.count
        let prefix = recommendationCount == 1
            ? "I have one tuning recommendation."
            : "I have \(recommendationCount) tuning recommendations."
        return "\(prefix) \(recommendation.rationale)"
    }
}
