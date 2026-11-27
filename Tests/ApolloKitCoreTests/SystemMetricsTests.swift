import Foundation
import Testing
@testable import ApolloKitCore

@Suite struct SystemMetricsTests {
    private func sample(uptime: TimeInterval, cpu: CPUTicks? = nil, network: [NetworkInterfaceCounters] = []) -> SystemMetricsSample {
        SystemMetricsSample(uptime: uptime, cpu: cpu, memory: nil, network: network, gpuUsage: nil)
    }

    @Test func cpuUsageIsBusyShareOfElapsedTicks() {
        let before = CPUTicks(user: 100, system: 50, idle: 800, nice: 50)
        let after = CPUTicks(user: 160, system: 70, idle: 900, nice: 70)
        #expect(after.usage(since: before) == 0.5)
    }

    @Test func cpuUsageSurvivesCounterWraparound() {
        let before = CPUTicks(user: .max - 9, system: 0, idle: .max - 29, nice: 0)
        let after = CPUTicks(user: 10, system: 0, idle: 10, nice: 0)
        // 20 busy ticks, 40 idle ticks across the wrap.
        #expect(after.usage(since: before) == 20.0 / 60.0)
    }

    @Test func cpuUsageIsUnknownWhenNoTicksElapsed() {
        let ticks = CPUTicks(user: 1, system: 1, idle: 1, nice: 1)
        #expect(ticks.usage(since: ticks) == nil)
    }

    @Test func memoryCountsAppWiredAndCompressedPages() {
        let memory = MemoryUsage(pageSize: 16_384, internalPages: 1_000, purgeablePages: 200, wiredPages: 300, compressorPages: 100, totalBytes: 64 * 1_048_576)
        #expect(memory.usedBytes == 1_200 * 16_384)
        #expect(memory.fraction == Double(1_200 * 16_384) / Double(64 * 1_048_576))
    }

    @Test func networkRateCountsOnlyPhysicalInterfacesSeenInBothSamples() {
        let previous = sample(uptime: 10, network: [
            .init(name: "en0", receivedBytes: 1_000, sentBytes: 500),
            .init(name: "utun3", receivedBytes: 0, sentBytes: 0),
        ])
        let current = sample(uptime: 12, network: [
            .init(name: "en0", receivedBytes: 5_000, sentBytes: 1_500),
            .init(name: "utun3", receivedBytes: 4_000, sentBytes: 1_000),
            .init(name: "en5", receivedBytes: 9_999_999, sentBytes: 9_999_999),
        ])
        let metrics = SystemMetrics(from: previous, to: current)
        #expect(metrics.downloadBytesPerSecond == 2_000)
        #expect(metrics.uploadBytesPerSecond == 500)
    }

    @Test func networkCounterResetDoesNotProduceNegativeRate() {
        let previous = sample(uptime: 0, network: [.init(name: "en0", receivedBytes: 10_000, sentBytes: 10_000)])
        let current = sample(uptime: 1, network: [.init(name: "en0", receivedBytes: 100, sentBytes: 20_000)])
        let metrics = SystemMetrics(from: previous, to: current)
        #expect(metrics.downloadBytesPerSecond == 0)
        #expect(metrics.uploadBytesPerSecond == 10_000)
    }

    @Test func firstSampleHasNoRates() {
        let metrics = SystemMetrics(from: nil, to: sample(uptime: 5, cpu: CPUTicks(user: 1, system: 1, idle: 1, nice: 1)))
        #expect(metrics.cpuUsage == nil)
        #expect(metrics.downloadBytesPerSecond == nil)
    }

    @Test func readerReturnsLiveCounters() {
        let sample = SystemMetricsReader().sample()
        #expect(sample.cpu != nil)
        #expect((sample.memory?.totalBytes ?? 0) > 0)
    }
}
