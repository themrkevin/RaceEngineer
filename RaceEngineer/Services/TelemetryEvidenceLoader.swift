import CarPerformanceTuningKit
import Foundation
import TelemetryKit

public struct TelemetryEvidenceLoadResult: Sendable {
    public let inspection: RecordedSessionInspection
    public let cornerEvidence: [CornerEvidence]

    public init(inspection: RecordedSessionInspection, cornerEvidence: [CornerEvidence]) {
        self.inspection = inspection
        self.cornerEvidence = cornerEvidence
    }
}

public struct TelemetryEvidenceLoader: Sendable {
    private let inspector: RecordedSessionInspector
    private let eventDetector: TelemetryEventDetector
    private let cornerAnalyzer: CornerPerformanceAnalyzer
    private let evidenceExtractor: CornerEvidenceExtractor

    public init(
        inspector: RecordedSessionInspector = .init(),
        eventDetector: TelemetryEventDetector = .init(),
        cornerAnalyzer: CornerPerformanceAnalyzer = .init(),
        evidenceExtractor: CornerEvidenceExtractor = .init()
    ) {
        self.inspector = inspector
        self.eventDetector = eventDetector
        self.cornerAnalyzer = cornerAnalyzer
        self.evidenceExtractor = evidenceExtractor
    }

    public func load(
        fileURL: URL,
        progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> TelemetryEvidenceLoadResult {
        try await Task.detached(priority: .userInitiated) { [inspector, eventDetector, cornerAnalyzer, evidenceExtractor] in
            let packetResult = try inspector.loadPackets(fileURL: fileURL, progress: progress)
            let events = eventDetector.detect(
                packets: packetResult.packets,
                sampleRate: packetResult.header.sampleRate
            )
            let windows = cornerAnalyzer.analyze(
                packets: packetResult.packets,
                events: events,
                sampleRate: packetResult.header.sampleRate
            )
            let evidence = evidenceExtractor.extract(
                packets: packetResult.packets,
                windows: windows,
                sampleRate: packetResult.header.sampleRate
            )
            let inspection = try inspector.inspect(fileURL: fileURL)
            return TelemetryEvidenceLoadResult(inspection: inspection, cornerEvidence: evidence)
        }.value
    }
}