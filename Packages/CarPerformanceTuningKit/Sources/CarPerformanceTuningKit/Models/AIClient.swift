import TelemetryKit

public protocol TuningAIClient: Sendable {
    func generateResponse(for request: TuningRequest) async throws -> TuningResponse
}

public typealias AIClient = TuningAIClient

/// Deterministic POC stand-in for a real AI client; encodes only the acceleration-deployment heuristic (Scenario 2).
public struct MockAIClient: TuningAIClient {
    public let highThrottleThreshold: Float
    public let accelerationRatioThreshold: Float

    public init(highThrottleThreshold: Float = 0.8, accelerationRatioThreshold: Float = 0.6) {
        self.highThrottleThreshold = highThrottleThreshold
        self.accelerationRatioThreshold = accelerationRatioThreshold
    }

    public func generateResponse(for request: TuningRequest) async throws -> TuningResponse {
        let cornerEvidence = request.evidence.cornerEvidence
        let flagged: [CornerEvidence]
        if cornerEvidence.isEmpty {
            flagged = []
        } else {
            let medianAcceleration = median(of: cornerEvidence.map(\.exitAccelerationEstimateMetersPerSecondSquared))
            flagged = cornerEvidence.filter { evidence in
                evidence.exitThrottle >= highThrottleThreshold &&
                evidence.exitAccelerationEstimateMetersPerSecondSquared < medianAcceleration * accelerationRatioThreshold
            }
        }

        let evidenceReferences = flagged.map {
            EvidenceReference(
                cornerIndex: $0.cornerIndex,
                metric: "exitAccelerationEstimateMetersPerSecondSquared",
                value: Double($0.exitAccelerationEstimateMetersPerSecondSquared)
            )
        }

        let currentFinalGear = request.setupSnapshot.values["transmission.finalGear"]?.rawValue
        let recommendation = TuningRecommendation(
            category: .accelerationDeployment,
            confidence: cornerEvidence.isEmpty ? 0.55 : min(1, Float(flagged.count) / Float(cornerEvidence.count) + 0.3),
            proposedChanges: [
                SetupChangeSuggestion(
                    settingPath: "transmission.finalGear",
                    currentValue: currentFinalGear,
                    proposedValue: "shorter final gear ratio",
                    direction: .increase
                )
            ],
            rationale: flagged.isEmpty
                ? "Based on your description, start with a small change to the final gear ratio and retest under the same conditions."
                : "\(flagged.count) of \(cornerEvidence.count) corner exits show high throttle with below-median acceleration.",
            evidenceReferences: evidenceReferences
        )

        let answer = flagged.isEmpty
            ? "I recommend starting with a small final gear ratio adjustment, then retesting the same acceleration zones. Make one change at a time so we can tell whether the car responds as expected."
            : "The telemetry supports a final gear ratio adjustment. \(recommendation.rationale) Make one small change at a time and retest the same corners."
        return TuningResponse(answer: answer, recommendations: [recommendation])
    }

    private func median(of values: [Float]) -> Float {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }
}

public typealias MockTuningAIClient = MockAIClient
