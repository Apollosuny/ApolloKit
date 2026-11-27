import ApolloKitCore
import AppKit
import SwiftUI

/// Status item: the app glyph plus free space or scan/cleanup progress, then the chosen system readings.
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let shownMetrics = MenuBarMetric.allCases.filter(model.preferences.showsInMenuBar)
        if shownMetrics.isEmpty {
            HStack(spacing: 4) {
                statusIcon
                if let statusText {
                    Text(statusText).monospacedDigit()
                }
            }
        } else {
            // A status item keeps only one image and one text, so per-metric icons have to be drawn into one image.
            Image(nsImage: MenuBarLabelRenderer.image(
                MenuBarMetricsLabel(
                    statusSymbol: statusSymbol,
                    statusText: statusText,
                    metrics: model.systemMetrics.metrics,
                    shownMetrics: shownMetrics
                )
            ))
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        if let statusSymbol {
            Image(systemName: statusSymbol)
        } else {
            Image(nsImage: MenuBarGlyph.image)
        }
    }

    /// `nil` shows the app's own glyph; progress and warnings use system symbols.
    private var statusSymbol: String? {
        switch model.phase {
        case .scanning: "sparkle.magnifyingglass"
        case .cleaning: "sparkles"
        case .idle: model.isDiskSpaceLow ? "exclamationmark.triangle.fill" : nil
        }
    }

    private var statusText: String? {
        switch model.phase {
        case .scanning:
            return "\(Int(model.scanEstimate.fraction * 100))%"
        case .cleaning(let completed, let total):
            return "\(completed)/\(total)"
        case .idle:
            guard model.preferences.showsFreeSpaceInMenuBar, let disk = model.diskSpace else { return nil }
            return disk.availableBytes.fileSize
        }
    }
}

/// Draws a label view as a template image, so the menu bar tints it for light, dark and highlighted states.
@MainActor
enum MenuBarLabelRenderer {
    static func image(_ content: some View) -> NSImage {
        let renderer = ImageRenderer(content: content.foregroundStyle(.black))
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        let image = renderer.nsImage ?? MenuBarGlyph.image
        image.isTemplate = true
        image.accessibilityDescription = "ApolloKit"
        return image
    }
}

/// The app glyph and status, a hairline, then one icon-and-value pair per metric.
private struct MenuBarMetricsLabel: View {
    let statusSymbol: String?
    let statusText: String?
    let metrics: SystemMetrics
    let shownMetrics: [MenuBarMetric]

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                if let statusSymbol {
                    Image(systemName: statusSymbol)
                } else {
                    Image(nsImage: MenuBarGlyph.image).renderingMode(.template)
                }
                if let statusText {
                    Text(statusText)
                }
            }
            Rectangle()
                .frame(width: 1, height: 12)
                .opacity(0.3)
            HStack(spacing: 9) {
                ForEach(shownMetrics) { metric in
                    item(metric)
                }
            }
        }
        .font(.system(size: 12, weight: .medium))
        .monospacedDigit()
        .fixedSize()
        .frame(height: 22)
    }

    @ViewBuilder
    private func item(_ metric: MenuBarMetric) -> some View {
        switch metric {
        case .cpu:
            percentItem(symbol: "cpu", fraction: metrics.cpuUsage)
        case .gpu:
            if let gpu = metrics.gpuUsage {
                percentItem(symbol: "cube", fraction: gpu)
            }
        case .memory:
            percentItem(symbol: "memorychip", fraction: metrics.memory?.fraction)
        case .network:
            VStack(alignment: .trailing, spacing: -1) {
                rateLine("↑", metrics.uploadBytesPerSecond)
                rateLine("↓", metrics.downloadBytesPerSecond)
            }
            .font(.system(size: 9, weight: .medium))
        }
    }

    private func percentItem(symbol: String, fraction: Double?) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
            fixedWidth(MetricFormat.percent(fraction), widest: "88%")
        }
    }

    private func rateLine(_ arrow: String, _ bytesPerSecond: Double?) -> some View {
        HStack(spacing: 2) {
            Text(arrow)
            fixedWidth(MetricFormat.compactRate(bytesPerSecond), widest: "999M")
        }
    }

    /// Reserves the width of the widest value so the status item does not shift as numbers change.
    private func fixedWidth(_ text: String, widest: String) -> some View {
        Text(widest)
            .hidden()
            .overlay(alignment: .trailing) { Text(text) }
    }
}

enum MetricFormat {
    static func percent(_ fraction: Double?) -> String {
        guard let fraction else { return "–" }
        return "\(Int((fraction * 100).rounded()))%"
    }

    /// Short enough for the menu bar: "840K", "1.2M". Decimal units, as Finder and Activity Monitor use.
    static func compactRate(_ bytesPerSecond: Double?) -> String {
        guard let bytesPerSecond else { return "–" }
        let units: [(Double, String)] = [(1e9, "G"), (1e6, "M"), (1e3, "K")]
        for (scale, unit) in units where bytesPerSecond >= scale {
            let value = bytesPerSecond / scale
            return value < 10 ? String(format: "%.1f%@", value, unit) : "\(Int(value))\(unit)"
        }
        return "\(Int(bytesPerSecond))B"
    }

    static func rate(_ bytesPerSecond: Double?) -> String {
        guard let bytesPerSecond else { return "–" }
        return "\(Int64(bytesPerSecond).fileSize)/s"
    }
}

/// The app icon's platter, drawn as a template image so it follows the menu bar's appearance.
enum MenuBarGlyph {
    static let image: NSImage = {
        let svg = ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 18 18" width="18" height="18"><path d="M4.9 9a4.1 4.1 0 1 0 8.2 0a4.1 4.1 0 1 0 -8.2 0ZM7.2 9a1.8 1.8 0 1 1 3.6 0a1.8 1.8 0 1 1 -3.6 0ZM16.19 7.73A7.3 7.3 0 1 1 11.5 2.14L10.66 4.44A4.85 4.85 0 1 0 13.78 8.16Z" fill="#000" fill-rule="evenodd"/><path d="M12.49 1.3A7.3 7.3 0 0 1 17.18 6.9L14.77 7.32A4.85 4.85 0 0 0 11.65 3.61Z" fill="#000"/></svg>"##
        let image = NSImage(data: Data(svg.utf8)) ?? NSImage(systemSymbolName: "internaldrive", accessibilityDescription: nil)!
        image.size = NSSize(width: 16, height: 16)
        image.isTemplate = true
        image.accessibilityDescription = "ApolloKit"
        return image
    }()
}

/// Compact popover: disk, latest findings, two actions. Deletion always goes through the main window's review.
struct MenuBarPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    private let topGroupCount = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let disk = model.diskSpace {
                diskSection(disk)
            }
            SystemMetricsSection(metrics: model.systemMetrics.metrics)
            Divider()
            findingsSection
            actions
            if !model.ports.developerPorts.isEmpty {
                Divider()
                portsSection
            }
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 290)
        .onAppear {
            model.refreshDiskSpace()
            model.ports.reload()
            model.openMainWindow = { [openWindow] in openWindow(id: ApolloKitApp.mainWindowID) }
            model.systemMetrics.setPanelVisible(true)
        }
        .onDisappear {
            model.systemMetrics.setPanelVisible(false)
        }
    }

    private func diskSection(_ disk: DiskSpace) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Macintosh HD")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(disk.availableBytes.fileSize) available")
                    .monospacedDigit()
                    .foregroundStyle(model.isDiskSpaceLow ? Color.accentText : .primary)
            }
            .font(.caption)
            DiskUsageBar(
                segments: [
                    .init(id: "used", bytes: disk.usedBytes, color: model.isDiskSpaceLow ? .accentColor : .usedSpace),
                    .init(id: "available", bytes: disk.availableBytes, color: .clear),
                ],
                height: 6
            )
        }
    }

    @ViewBuilder
    private var findingsSection: some View {
        switch model.phase {
        case .scanning:
            VStack(alignment: .leading, spacing: 6) {
                Text("\(model.liveTotalBytes.fileSize) found so far")
                    .font(.system(size: 17, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy, value: model.liveTotalBytes)
                TimelineView(.animation(minimumInterval: 0.25)) { context in
                    ProgressView(value: model.scanEstimate.displayed(at: context.date))
                }
                Text(model.scanStatus?.currentItem ?? "Scanning…")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        case .cleaning(let completed, let total):
            VStack(alignment: .leading, spacing: 6) {
                Text("Cleaning \(min(completed + 1, total)) of \(total)…")
                    .font(.system(size: 17, weight: .semibold))
                    .monospacedDigit()
                ProgressView(value: Double(completed), total: Double(max(total, 1)))
                if let name = model.cleaningItemName {
                    Text(name)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        case .idle:
            if let report = model.report {
                reportSummary(report)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Not scanned yet").font(.system(size: 17, weight: .semibold))
                    Text("Scan to find caches and build artifacts.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func reportSummary(_ report: ScanReport) -> some View {
        let groups = model.groupsWithFindings
        let otherBytes = groups.dropFirst(topGroupCount).reduce(0) { $0 + model.totalBytes(in: $1) }

        return VStack(alignment: .leading, spacing: 8) {
            Text("\(model.safeBytes.fileSize) can be freed")
                .font(.system(size: 17, weight: .semibold))
                .monospacedDigit()

            VStack(spacing: 5) {
                ForEach(groups.prefix(topGroupCount)) { group in
                    summaryRow(title: group.title, bytes: model.totalBytes(in: group)) {
                        GroupIcon(group: group, size: 16)
                    }
                }
                if otherBytes > 0 {
                    summaryRow(title: "Other", bytes: otherBytes) {
                        Image(systemName: "ellipsis.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                    }
                }
            }

            TimelineView(.everyMinute) { _ in
                Group {
                    if model.showsCompletion, let outcome = model.lastOutcome {
                        Text("Freed \(outcome.reclaimedBytes.fileSize) · scanned \(report.finishedAt, format: .relative(presentation: .named))")
                    } else {
                        Text("Scanned \(report.finishedAt, format: .relative(presentation: .named))")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func summaryRow<Icon: View>(title: String, bytes: Int64, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: 8) {
            icon()
            Text(title).lineLimit(1)
            Spacer()
            Text(bytes.fileSize)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .font(.callout)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if model.isBusy {
                Button { model.cancel() } label: {
                    Text("Stop").frame(maxWidth: .infinity)
                }
                .secondaryActionStyle()
            } else if model.report == nil {
                // Before the first scan there is nothing to review, so Scan is the only action.
                Button { model.startScan() } label: {
                    Text("Scan").frame(maxWidth: .infinity)
                }
                .prominentActionStyle()
            } else {
                Button { showMainWindow() } label: {
                    Text("Review…").frame(maxWidth: .infinity)
                }
                .secondaryActionStyle()
                .disabled(model.report?.items.isEmpty ?? true)

                Button { model.startScan() } label: {
                    Text("Scan Again").frame(maxWidth: .infinity)
                }
                .prominentActionStyle()
            }
        }
        .controlSize(.large)
    }

    private var portsSection: some View {
        let ports = model.ports.developerPorts
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Listening Ports").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button(ports.count > maxPortRows ? "All \(ports.count)" : "Manage") {
                    model.requestedSidebarSelection = .ports
                    showMainWindow()
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
            ForEach(ports.prefix(maxPortRows)) { port in
                MenuBarPortRow(port: port)
            }
        }
    }

    private let maxPortRows = 4

    private var footer: some View {
        HStack(spacing: 12) {
            Button("Open ApolloKit") { showMainWindow() }
                .keyboardShortcut("o")
            Spacer()
            Button {
                AppActivation.bringToFront()
                openSettings()
            } label: {
                Image(systemName: "gearshape")
            }
            .help("Settings")
            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .help("Quit ApolloKit")
            .keyboardShortcut("q")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
        .font(.callout)
    }

    private func showMainWindow() {
        model.openMainWindow = { [openWindow] in openWindow(id: ApolloKitApp.mainWindowID) }
        model.showMainWindow()
    }
}

/// CPU, GPU, memory and network readings, in the same caption-plus-bar style as the disk row.
private struct SystemMetricsSection: View {
    let metrics: SystemMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            meterRow("CPU", fraction: metrics.cpuUsage, detail: MetricFormat.percent(metrics.cpuUsage))
            if let gpu = metrics.gpuUsage {
                meterRow("GPU", fraction: gpu, detail: MetricFormat.percent(gpu))
            }
            if let memory = metrics.memory {
                meterRow(
                    "Memory",
                    fraction: memory.fraction,
                    detail: "\(Int64(memory.usedBytes).fileSize) of \(Int64(memory.totalBytes).fileSize)"
                )
            }
            HStack(alignment: .firstTextBaseline) {
                Text("Network").foregroundStyle(.secondary)
                Spacer()
                Text("↓ \(MetricFormat.rate(metrics.downloadBytesPerSecond))   ↑ \(MetricFormat.rate(metrics.uploadBytesPerSecond))")
                    .monospacedDigit()
            }
            .font(.caption)
        }
    }

    private func meterRow(_ title: String, fraction: Double?, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).foregroundStyle(.secondary)
                Spacer()
                Text(detail).monospacedDigit()
            }
            .font(.caption)
            let permille = Int64(((fraction ?? 0) * 1000).rounded())
            DiskUsageBar(
                segments: [
                    .init(id: "used", bytes: permille, color: .usedSpace),
                    .init(id: "free", bytes: 1000 - permille, color: .clear),
                ],
                height: 4
            )
        }
        .accessibilityElement(children: .combine)
    }
}

/// One port in the popover. Stop needs a second click instead of a dialog, which popovers handle poorly.
private struct MenuBarPortRow: View {
    @Environment(AppModel.self) private var model
    let port: ListeningPort
    @State private var isConfirmingStop = false

    var body: some View {
        let ports = model.ports
        HStack(spacing: 8) {
            Button { ports.open(port) } label: {
                HStack(spacing: 8) {
                    Text(String(port.port))
                        .monospacedDigit()
                        .fontWeight(.medium)
                        .frame(minWidth: 40, alignment: .leading)
                    Text(subtitle)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open http://localhost:\(String(port.port))")

            Spacer(minLength: 4)

            if ports.stoppingPortIDs.contains(port.id) {
                ProgressView().controlSize(.mini)
            } else if ports.unresponsivePortIDs.contains(port.id) {
                Button("Force Stop") { ports.stop(port, force: true) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
            } else if ports.canStop(port) {
                if isConfirmingStop {
                    Button("Stop?") { ports.stop(port) }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.red)
                } else {
                    Button { isConfirmingStop = true } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Stop \(port.processName)")
                }
            }
        }
        .font(.callout)
        .task(id: isConfirmingStop) {
            // An unanswered confirmation reverts, so a later stray click can't stop the process.
            guard isConfirmingStop else { return }
            try? await Task.sleep(for: .seconds(3))
            isConfirmingStop = false
        }
    }

    private var subtitle: String {
        let project = port.projectURL(homeDirectory: model.ports.homeDirectory)?.lastPathComponent
        return [port.processName, project].compactMap { $0 }.joined(separator: " · ")
    }
}
