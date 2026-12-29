/// Top-level AI response for one `TuningRequest`.
public struct TuningResponse: Sendable, Equatable, Codable {
    public let answer: String
    public let recommendations: [TuningRecommendation]

    public init(answer: String, recommendations: [TuningRecommendation]) {
        self.answer = answer
        self.recommendations = recommendations
    }

    public init(recommendations: [TuningRecommendation]) {
        let recommendationCount = recommendations.count
        if let recommendation = recommendations.first {
            let prefix = recommendationCount == 1
                ? "I have one tuning recommendation."
                : "I have \(recommendationCount) tuning recommendations."
            self.answer = "\(prefix) \(recommendation.rationale)"
        } else {
            self.answer = "Tell me what the car is doing and I will suggest a setup change to test."
        }
        self.recommendations = recommendations
    }
}
