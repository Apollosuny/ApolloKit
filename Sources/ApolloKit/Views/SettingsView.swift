import ApolloKitCore
import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            ScanLocationsSettings()
                .tabItem { Label("Locations", systemImage: "folder") }
            RulesSettings()
                .tabItem { Label("Rules", systemImage: "list.bullet.rectangle") }
            NeverCleanSettings()
                .tabItem { Label("Never Clean", systemImage: "hand.raised") }
        }
        .frame(width: 620, height: 520)
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @State private var launchAtLoginStatus = SMAppService.mainApp.status
    @State private var launchAtLoginError: String?

    var body: some View {
        @Bindable var preferences = model.preferences

        Form {
            Section {
                Toggle("Show ApolloKit in the menu bar", isOn: $preferences.showsMenuBarExtra)
                Toggle("Show free space next to the icon", isOn: $preferences.showsFreeSpaceInMenuBar)
                    .disabled(!preferences.showsMenuBarExtra)
                LabeledContent("Show next to the icon") {
                    HStack(spacing: 12) {
                        ForEach(MenuBarMetric.allCases) { metric in
                            Toggle(metric.title, isOn: Binding(
                                get: { preferences.showsInMenuBar(metric) },
                                set: { preferences.setShowsInMenuBar($0, metric) }
                            ))
                            .toggleStyle(.checkbox)
                        }
                    }
                }
                .disabled(!preferences.showsMenuBarExtra)
                Toggle("Start in the menu bar without opening the window", isOn: $preferences.startsInMenuBar)
                    .disabled(!preferences.showsMenuBarExtra)
            } header: {
                Text("Menu Bar")
            } footer: {
                Text("When the window is closed, ApolloKit keeps running in the menu bar and leaves the Dock.")
                    .foregroundStyle(.secondary)
            }

            LowSpaceSettings()

            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(
                    get: { launchAtLoginStatus == .enabled },
                    set: { setLaunchAtLogin($0) }
                ))
                if launchAtLoginStatus == .requiresApproval {
                    HStack {
                        Text("Allow ApolloKit in Login Items to finish enabling.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let launchAtLoginError {
                    Text(launchAtLoginError)
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = "Could not update login item: \(error.localizedDescription)"
        }
        launchAtLoginStatus = SMAppService.mainApp.status
    }
}

private struct LowSpaceSettings: View {
    @Environment(AppModel.self) private var model
    @State private var authorization: Notifier.Authorization?

    private static let thresholds: [Int64] = [10_000_000_000, 20_000_000_000, 50_000_000_000, 100_000_000_000]

    var body: some View {
        @Bindable var preferences = model.preferences

        Section {
            Toggle("Warn when free space is low", isOn: $preferences.warnsWhenDiskSpaceLow)
                .onChange(of: preferences.warnsWhenDiskSpaceLow) { _, warns in
                    if warns { Task { await model.notifier.requestAuthorization(); await refresh() } }
                }
            Picker("Warn below", selection: $preferences.lowDiskSpaceThresholdBytes) {
                ForEach(Self.thresholds, id: \.self) { Text($0.fileSize).tag($0) }
            }
            .disabled(!preferences.warnsWhenDiskSpaceLow)
            Toggle("Scan in the background to estimate what can be cleaned", isOn: $preferences.scansWhenDiskSpaceLow)
                .disabled(!preferences.warnsWhenDiskSpaceLow)
            if preferences.warnsWhenDiskSpaceLow, authorization == .denied {
                HStack {
                    Text("Notifications are turned off for ApolloKit.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Notification Settings") { model.notifier.openNotificationSettings() }
                }
            }
        } header: {
            Text("Low Disk Space")
        } footer: {
            Text("At most one warning a day. The menu bar icon turns into a warning sign below this threshold.")
                .foregroundStyle(.secondary)
        }
        .task { await refresh() }
    }

    private func refresh() async {
        authorization = await model.notifier.authorization()
    }
}

private struct ScanLocationsSettings: View {
    @Environment(AppModel.self) private var model
    @State private var highlighted = Set<URL>()

    var body: some View {
        let preferences = model.preferences

        VStack(alignment: .leading, spacing: 10) {
            Text("Project folders are searched recursively for build artifacts such as node_modules, .build, target and Pods. Folders in your home folder that hold git repositories are found automatically.")
                .foregroundStyle(.secondary)

            List(preferences.projectRoots, id: \.self, selection: $highlighted) { url in
                HStack {
                    Label(url.path, systemImage: "folder")
                    Spacer()
                    Text(preferences.projectRootList.isDetected(url) ? "Found automatically" : "Added")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .listStyle(.bordered)

            HStack {
                Button("Add Folder…", systemImage: "plus") {
                    preferences.addProjectRoots(ProjectFolderPanel.choose())
                }
                Button("Remove", systemImage: "minus") {
                    preferences.removeProjectRoots(Array(highlighted))
                    highlighted.removeAll()
                }
                .disabled(highlighted.isEmpty)
                Spacer()
                if !preferences.projectRootList.removed.isEmpty {
                    Button("Restore Removed (\(preferences.projectRootList.removed.count))") {
                        preferences.addProjectRoots(preferences.projectRootList.removed)
                    }
                    .help(preferences.projectRootList.removed.map(\.path).joined(separator: "\n"))
                }
            }

            ActiveProjectSettings()

            Divider()
                .padding(.vertical, 6)

            LargeFileSettings()
        }
        .padding(20)
    }

}

enum ProjectFolderPanel {
    /// Asks for folders to search for projects; empty when cancelled.
    @MainActor
    static func choose() -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        return panel.runModal() == .OK ? panel.urls : []
    }
}

private struct ActiveProjectSettings: View {
    @Environment(AppModel.self) private var model

    private static let days = [7, 14, 30, 90, 180]

    var body: some View {
        @Bindable var preferences = model.preferences

        VStack(alignment: .leading, spacing: 8) {
            Picker("Projects are active if changed within", selection: $preferences.activeProjectDays) {
                ForEach(Self.days, id: \.self) { Text("\($0) days").tag($0) }
            }
            .fixedSize()
            Text("Build artifacts of active projects are not pre-selected. Changes apply to the next scan.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

private struct LargeFileSettings: View {
    @Environment(AppModel.self) private var model

    private static let thresholds: [Int64] = [50_000_000, 100_000_000, 250_000_000, 500_000_000, 1_000_000_000]

    var body: some View {
        @Bindable var preferences = model.preferences

        VStack(alignment: .leading, spacing: 8) {
            Picker("Large files at least", selection: $preferences.largeFileMinimumBytes) {
                ForEach(Self.thresholds, id: \.self) { Text($0.fileSize).tag($0) }
            }
            .fixedSize()
            Text("Searched in \(LargeFileSearch.defaultHomeRelativeRoots.map { "~/\($0)" }.formatted(.list(type: .and))). Git repositories, project folders and app bundles are skipped.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

private struct RulesSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let preferences = model.preferences

        Form {
            ForEach(RuleGroup.allCases) { group in
                Section(group.title) {
                    ForEach(RuleCatalog.all.filter { $0.group == group }) { rule in
                        Toggle(isOn: Binding(
                            get: { preferences.isEnabled(rule) },
                            set: { preferences.setEnabled($0, for: rule) }
                        )) {
                            HStack(spacing: 6) {
                                Text(rule.title)
                                RiskBadge(risk: rule.risk)
                            }
                            Text(rule.detail)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct NeverCleanSettings: View {
    @Environment(AppModel.self) private var model
    @State private var highlighted = Set<URL>()

    var body: some View {
        let preferences = model.preferences

        VStack(alignment: .leading, spacing: 10) {
            Text("ApolloKit never offers these for removal and refuses to remove them, anything inside them, or any folder that contains them. Add items from the context menu in Smart Scan or Disk Map, or here.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            List(preferences.excludedPaths, id: \.self, selection: $highlighted) { url in
                Label(url.path, systemImage: "hand.raised")
            }
            .listStyle(.bordered)
            .overlay {
                if preferences.excludedPaths.isEmpty {
                    Text("Nothing excluded").foregroundStyle(.secondary)
                }
            }

            HStack {
                Button("Add…", systemImage: "plus") { choose() }
                Button("Remove", systemImage: "minus") {
                    preferences.excludedPaths.removeAll { highlighted.contains($0) }
                    highlighted.removeAll()
                }
                .disabled(highlighted.isEmpty)
            }
            Text("Removed entries show up again after the next scan.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(20)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.showsHiddenFiles = true
        panel.prompt = "Never Clean"
        if panel.runModal() == .OK {
            model.neverClean(panel.urls)
        }
    }
}
