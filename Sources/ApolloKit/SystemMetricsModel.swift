import ApolloKitCore
import Foundation
import Observation

/// A reading the user can put next to the menu bar icon.
enum MenuBarMetric: String, CaseIterable, Identifiable {
    case cpu, gpu, memory, network

    var id: Self { self }

    var title: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "Memory"
        case .network: "Network"
        }
    }
}

/// Live CPU, GPU, memory and network readings. Samples only while something on screen shows them:
/// the menu bar label (when metrics are enabled there) or the open menu bar panel.
@MainActor
@Observable
final class SystemMetricsModel {
    private(set) var metrics = SystemMetrics()

    /// Whether the menu bar label currently shows any metric; read through observation so Settings changes
    /// start or stop sampling without the views having to tell this model.
    @ObservationIgnored var labelNeedsMetrics: () -> Bool = { false } {
        didSet { observeLabelDemand() }
    }

    @ObservationIgnored private let reader = SystemMetricsReader()
    @ObservationIgnored private var previousSample: SystemMetricsSample?
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private var isLabelShowingMetrics = false
    @ObservationIgnored private var isPanelVisible = false

    private static let interval: Duration = .seconds(2)
    /// The first rate needs two samples; a short gap gets numbers on screen without waiting a full interval.
    private static let firstInterval: Duration = .milliseconds(500)

    func setPanelVisible(_ visible: Bool) {
        isPanelVisible = visible
        updatePolling()
    }

    private func observeLabelDemand() {
        isLabelShowingMetrics = withObservationTracking {
            labelNeedsMetrics()
        } onChange: {
            Task { @MainActor [weak self] in self?.observeLabelDemand() }
        }
        updatePolling()
    }

    private func updatePolling() {
        let isNeeded = isLabelShowingMetrics || isPanelVisible
        if isNeeded, pollingTask == nil {
            pollingTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    let isFirstSample = self.previousSample == nil
                    await self.takeSample()
                    try? await Task.sleep(for: isFirstSample ? Self.firstInterval : Self.interval)
                }
            }
        } else if !isNeeded, let task = pollingTask {
            task.cancel()
            pollingTask = nil
            // A later restart must not compute rates across the paused gap.
            previousSample = nil
        }
    }

    private func takeSample() async {
        let reader = reader
        let sample = await Task.detached(priority: .utility) { reader.sample() }.value
        guard !Task.isCancelled else { return }
        metrics = SystemMetrics(from: previousSample, to: sample)
        previousSample = sample
    }
}
