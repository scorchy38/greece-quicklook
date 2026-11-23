import SwiftUI
import GreeceKit

// MARK: - Shared layout

/// A live preview of a sample file above the settings that shape it.
private struct PreviewPage<Content: View>: View {
    @EnvironmentObject private var store: SettingsStore
    let samples: [(String, URL)]
    @Binding var selection: Int
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            LivePreview(url: samples[min(selection, samples.count - 1)].1, settings: store.settings)
                .frame(minHeight: 240, idealHeight: 340, maxHeight: 380)
                .accessibilityLabel("Live preview")
            Divider()
            Form { content() }
                .formStyle(.grouped)
                .frame(minHeight: 200)
        }
        .toolbar {
            if samples.count > 1 {
                ToolbarItem(placement: .principal) {
                    Picker("Sample", selection: $selection) {
                        ForEach(samples.indices, id: \.self) { index in Text(samples[index].0).tag(index) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .help("Choose a sample file")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    QuickLookPresenter.shared.show(samples[min(selection, samples.count - 1)].1)
                } label: {
                    Label("Open in Quick Look", systemImage: "eye")
                }
                .help("Open this sample in the real Quick Look panel")
            }
        }
    }
}

/// A size in typographic points.
private struct ValueStepper: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        Stepper(value: $value, in: range, step: 1) {
            LabeledContent(title) {
                Text("\(Int(value)) pt", comment: "A font size in typographic points").monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Markdown

struct MarkdownPage: View {
    @EnvironmentObject private var store: SettingsStore
    @SceneStorage("markdown.sample") private var sample = 0
    @Environment(\.colorScheme) private var scheme

    /// Whether previews are dark right now (the General appearance setting wins over the Mac's).
    private var previewsAreDark: Bool {
        switch store.settings.appearance {
        case .dark: return true
        case .light: return false
        case .system: return scheme == .dark
        }
    }

    var body: some View {
        PreviewPage(samples: [(String(localized: "Document", comment: "Sample file: a Markdown document"), Samples.markdown),
                              (String(localized: "Notebook", comment: "Sample file: a Jupyter notebook"), Samples.notebook)], selection: $sample) {
            Section {
                ReadingThemeGallery(selection: $store.settings.readingTheme, dark: previewsAreDark) { theme in
                    // A theme comes with its own typefaces; choosing one starts from them.
                    store.settings.readingTheme = theme.id
                    store.settings.readingFont = .theme
                }
            } header: {
                Text("Theme")
            } footer: {
                Text("Every reading theme has a light and a dark version and follows your Mac’s appearance.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Typography") {
                Picker("Font", selection: $store.settings.readingFont) {
                    ForEach(PreviewSettings.ReadingFont.allCases) { font in
                        Text(font == .theme ? String(localized: "Theme Default (\(store.settings.markdownTheme.name))",
                                                     comment: "Font menu item; the argument is a reading theme’s name")
                                            : font.title).tag(font)
                    }
                }
                ValueStepper(title: "Size", value: $store.settings.readingSize, range: 11...26)
                Picker("Line width", selection: $store.settings.readingWidth) {
                    ForEach(PreviewSettings.ReadingWidth.allCases) { width in Text(width.title).tag(width) }
                }
            }
            Section {
                Toggle("Show an outline beside long documents", isOn: $store.settings.showOutline)
                Toggle("Show front matter as properties", isOn: $store.settings.showFrontMatter)
            } header: {
                Text("Document")
            } footer: {
                Text("The outline appears when the preview is wide enough and the document has three or more sections.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Math", isOn: $store.settings.renderMath)
                Toggle("Mermaid diagrams", isOn: $store.settings.renderDiagrams)
                LabeledContent {
                    HStack(spacing: 10) {
                        DiagramSwatch(palette: store.settings.mermaidTheme.swatch(dark: previewsAreDark, settings: store.settings),
                                      card: store.settings.mermaidTheme.paintsCard)
                        Picker("Diagram theme", selection: $store.settings.diagramTheme) {
                            Section {
                                ForEach(DiagramTheme.all.filter(\.isAutomatic)) { theme in Text(theme.name).tag(theme.id) }
                            }
                            Section {
                                ForEach(DiagramTheme.all.filter(\.isBuiltIn)) { theme in Text(theme.name).tag(theme.id) }
                            } header: {
                                Text(verbatim: "Mermaid")
                            }
                            Section("Palettes") {
                                ForEach(DiagramTheme.all.filter { !$0.isAutomatic && !$0.isBuiltIn }) { theme in Text(theme.name).tag(theme.id) }
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                } label: {
                    Text("Diagram theme")
                }
                .disabled(!store.settings.renderDiagrams)
                Toggle("Load remote images", isOn: $store.settings.loadRemoteImages)
            } header: {
                Text("Rich content")
            } footer: {
                Text("Math and diagrams render on your Mac with bundled libraries. Remote images are the only content that ever touches the network; turn them off to keep previews fully offline.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Code

struct CodePage: View {
    @EnvironmentObject private var store: SettingsStore
    @SceneStorage("code.sample") private var sample = 0

    private var fonts: [String] {
        let installed = Set(NSFontManager.shared.availableFontFamilies)
        let candidates = ["Menlo", "Monaco", "JetBrains Mono", "Fira Code", "Cascadia Code", "Source Code Pro",
                          "IBM Plex Mono", "Iosevka", "Hack", "Berkeley Mono", "Monaspace Neon", "Courier New"]
        return ["SF Mono"] + candidates.filter(installed.contains)
    }

    var body: some View {
        PreviewPage(samples: [("Swift", Samples.swift), ("Python", Samples.python), ("JSON", Samples.json),
                              (String(localized: "Patch", comment: "Sample file: a code patch (diff)"), Samples.patch)], selection: $sample) {
            Section {
                Picker("Variant", selection: $store.settings.themeVariant) {
                    ForEach(PreviewSettings.ThemeVariant.allCases) { variant in Text(variantTitle(variant)).tag(variant) }
                }
                .disabled(selectedTheme.variants != .pair)
                CodeThemeGallery(selection: $store.settings.theme)
            } header: {
                Text("Theme")
            } footer: {
                Text(themeFooter)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Text") {
                Picker("Font", selection: $store.settings.codeFont) {
                    ForEach(fonts, id: \.self) { name in Text(name).tag(name) }
                }
                Picker("Weight", selection: $store.settings.codeFontWeight) {
                    ForEach(PreviewSettings.CodeFontWeight.allCases) { weight in Text(weight.title).tag(weight) }
                }
                ValueStepper(title: "Size", value: $store.settings.codeFontSize, range: 9...24)
                Picker("Tab width", selection: $store.settings.tabWidth) {
                    ForEach([2, 3, 4, 8], id: \.self) { width in Text("\(width) spaces", comment: "Tab width").tag(width) }
                }
            }
            Section {
                Toggle("Line numbers", isOn: $store.settings.lineNumbers)
                Toggle("Wrap long lines", isOn: $store.settings.wrapLines)
                Toggle("Format minified JSON", isOn: $store.settings.prettyPrint)
            } header: {
                Text("Layout")
            } footer: {
                Text("Greece highlights \(LanguageCatalog.languageCount) languages and \(LanguageCatalog.extensionCount) file extensions, decodes binary property lists, and keeps JSON keys in their original order when formatting.",
                     comment: "The arguments are how many programming languages and file name extensions Greece recognises")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var selectedTheme: CodeTheme { CodeTheme.named(store.settings.theme) ?? .default }

    private var themeFooter: String {
        let name = selectedTheme.name
        switch selectedTheme.variants {
        case .pair:
            return String(localized: "\(name) follows your Mac’s appearance. Choose a variant to keep it light or dark.",
                          comment: "The argument is a code theme’s name")
        case .dark:
            return String(localized: "\(name) is a dark theme and stays dark in either appearance.", comment: "The argument is a code theme’s name")
        case .light:
            return String(localized: "\(name) is a light theme and stays light in either appearance.", comment: "The argument is a code theme’s name")
        }
    }

    private func variantTitle(_ variant: PreviewSettings.ThemeVariant) -> String {
        let theme = selectedTheme
        switch variant {
        case .automatic:
            return String(localized: "Automatic", comment: "Code theme variant: follow the Mac’s appearance")
        case .light:
            return theme.lightName.map { String(localized: "Light (\($0))", comment: "Code theme variant; the argument is the variant’s own name") }
                ?? String(localized: "Light", comment: "Code theme variant or group")
        case .dark:
            return theme.darkName.map { String(localized: "Dark (\($0))", comment: "Code theme variant; the argument is the variant’s own name") }
                ?? String(localized: "Dark", comment: "Code theme variant or group")
        }
    }
}

// MARK: - Data

struct DataPage: View {
    @EnvironmentObject private var store: SettingsStore
    @SceneStorage("data.sample") private var sample = 0

    var body: some View {
        PreviewPage(samples: [("SQLite", Samples.sqlite), ("CSV", Samples.csv)], selection: $sample) {
            Section("Tables") {
                Toggle("Row numbers", isOn: $store.settings.rowNumbers)
                Picker("Show up to", selection: $store.settings.maxRows) {
                    // Counts are grouped the reader's way (1.000.000, 10,00,000) and take their plural form.
                    ForEach([1_000, 10_000, 100_000, 1_000_000], id: \.self) { count in
                        Text("\(count) rows", comment: "Most rows a table preview shows").tag(count)
                    }
                }
            }
            Section {
                Label("Click a column header to sort. Select rows and press ⌘C to copy them as tab-separated text.", systemImage: "hand.tap")
                Label("SQLite files open read-only and unchanged. Large tables page in as you scroll.", systemImage: "lock")
                Label("Tab- and pipe-separated files open in Greece. For .csv files, macOS keeps its own built-in table preview.", systemImage: "info.circle")
            } header: {
                Text("Good to know")
            }
            .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Archives & folders

struct FilesPage: View {
    @EnvironmentObject private var store: SettingsStore
    @SceneStorage("files.sample") private var sample = 0

    var body: some View {
        PreviewPage(samples: [(String(localized: "ZIP Archive", comment: "Sample file"), Samples.zip),
                              (String(localized: "Folder", comment: "Sample file"), Samples.folder)], selection: $sample) {
            Section {
                Toggle("Show hidden files", isOn: $store.settings.showHiddenFiles)
                Toggle("Keep folders on top", isOn: $store.settings.foldersFirst)
            } header: {
                Text("Listing")
            } footer: {
                Text("Greece reads ZIP, JAR, tar, gzip, bzip2 and xz without extracting anything. A compressed text file, such as a .log.gz, opens straight to its contents.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - General

struct GeneralPage: View {
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var status: ExtensionStatus
    @State private var confirmReset = false
    @State private var cliPath = CommandLineInstaller.installedPath
    @State private var cliMessage: AttributedString?
    @StateObject private var loginItem = LoginItem()
    @StateObject private var previewKinds = PreviewKinds()

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $store.settings.appearance) {
                    ForEach(PreviewSettings.Appearance.allCases) { appearance in Text(appearance.title).tag(appearance) }
                }
                .pickerStyle(.segmented)
                Toggle("Show the info bar", isOn: $store.settings.showInfoBar)
            } header: {
                Text("Previews")
            } footer: {
                Text("The info bar shows what a file is at a glance: its language, size, line or row count, and when it last changed.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Update previews when files change", isOn: $store.settings.liveUpdates)
                Picker("Remember scroll position", selection: $store.settings.rememberScroll) {
                    ForEach(PreviewSettings.Memory.allCases) { memory in Text(memory.title).tag(memory) }
                }
                Picker("Remember window size", selection: $store.settings.rememberWindowSize) {
                    ForEach(PreviewSettings.WindowMemory.allCases) { memory in Text(memory.title).tag(memory) }
                }
                Button("Forget Positions and Sizes") { store.settings.memoryGeneration += 1 }
            } header: {
                Text("While You Read")
            } footer: {
                Text("Save a file while its preview is open and the preview updates in place, at the same spot. Greece can also reopen files where you left off, and the window at the size you last chose.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                ForEach(previewKinds.kinds) { kind in
                    Toggle(isOn: Binding(get: { kind.isOn }, set: { previewKinds.set(kind.id, on: $0) })) {
                        Label {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(kind.name)
                                Text(kind.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: kind.symbol).foregroundStyle(Color.accentColor)
                        }
                    }
                }
            } header: {
                Text("Preview Kinds")
            } footer: {
                Text("Turn a kind off and macOS shows those files with its own viewer, as if Greece weren’t installed. The same switches are in System Settings › General › Login Items & Extensions › Quick Look.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Show Greece in the menu bar", isOn: $store.settings.showInMenuBar)
                Toggle("Keep a list of recently previewed files", isOn: $store.settings.recordRecents)
                Toggle("Open at login", isOn: Binding(get: { loginItem.isOn }, set: { loginItem.set($0) }))
                LabeledContent("Terminal command") {
                    HStack(spacing: 8) {
                        if let path = cliPath {
                            Text(path).font(.callout.monospaced()).foregroundStyle(.secondary)
                        }
                        Button(cliPath == nil ? String(localized: "Install", comment: "Installs the greece terminal command")
                                              : String(localized: "Reinstall", comment: "Installs the greece terminal command again")) {
                            switch CommandLineInstaller.install() {
                            case .success(let path):
                                cliPath = path
                                cliMessage = AttributedString(localized: "Type `greece file.md` in Terminal, or pipe text into `greece`.",
                                                              comment: "Keep the Markdown code spans: `greece` is the command")
                            case .failure(let error):
                                cliMessage = AttributedString(error.localizedDescription)
                            }
                        }
                    }
                }
                if let cliMessage {
                    Text(cliMessage).font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("Menu Bar and Terminal")
            } footer: {
                Text("The menu bar lists files you previewed and files Claude Code and Codex edited recently, read from their own session logs on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            UpdatesSection()

            Section("Quick Look") {
                LabeledContent("Status") {
                    switch status.state {
                    case .active: Label("On", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .checking: Text("Checking…").foregroundStyle(.secondary)
                    default: Label("Off", systemImage: "exclamationmark.circle.fill").foregroundStyle(.orange)
                    }
                }
                HStack {
                    if status.state != .active {
                        Button("Turn On Greece") { status.enable() }.disabled(status.working)
                    }
                    Button("Restart Quick Look") { status.resetQuickLook() }.disabled(status.working)
                    Button("Extension Settings…") { status.openExtensionSettings() }
                }
                if let message = status.message {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }

            Section {
                Button("Restore Default Settings…", role: .destructive) { confirmReset = true }
            }
        }
        .formStyle(.grouped)
        .onAppear { previewKinds.refresh() }
        .confirmationDialog("Restore all preview settings to their defaults?", isPresented: $confirmReset) {
            Button("Restore Defaults", role: .destructive) { store.reset() }
            Button("Cancel", role: .cancel) {}
        }
    }
}

// MARK: - About

struct AboutPage: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "1.0") (\(info?["CFBundleVersion"] as? String ?? "1"))"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: "Greece").font(.title2.weight(.semibold))
                        Text("Version \(version)", comment: "About page; the argument is the version and build, such as 1.0.0 (1)")
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .padding(.vertical, 6)
            }
            Section("Privacy") {
                Label("Previews are rendered on your Mac. Greece has no accounts, analytics or tracking.", systemImage: "lock.shield")
                Label("Files are opened read-only. Databases are never modified, and archives are never extracted.", systemImage: "doc.badge.clock")
                Label("Greece goes online only to check for updates and to load remote images in documents. You can turn both off.", systemImage: "network")
            }
            Section("Acknowledgements") {
                ForEach(Samples.licenses, id: \.name) { license in
                    DisclosureGroup(license.name) {
                        Text(license.text)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Helpers

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).scanHexInt64(&value)
        self.init(.sRGB,
                  red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255,
                  opacity: 1)
    }
}

import ServiceManagement

/// Open at login, through the system's login items.
@MainActor
final class LoginItem: ObservableObject {
    @Published private(set) var isOn = SMAppService.mainApp.status == .enabled

    func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("[Greece] login item: \(error)")
        }
        isOn = SMAppService.mainApp.status == .enabled
    }
}

// MARK: - Updates

/// Automatic checking and installing, a manual check, and what the last check found.
struct UpdatesSection: View {
    @ObservedObject private var updater = AppUpdater.shared

    var body: some View {
        Section {
            Toggle("Check for updates automatically",
                   isOn: Binding(get: { updater.automaticallyChecks }, set: { updater.setAutomaticChecks($0) }))
            Toggle("Download and install updates automatically",
                   isOn: Binding(get: { updater.automaticallyInstalls }, set: { updater.setAutomaticInstalls($0) }))
                .disabled(!updater.automaticallyChecks)
            LabeledContent {
                HStack(spacing: 8) {
                    if updater.isChecking { ProgressView().controlSize(.small) }
                    CheckForUpdatesButton()
                }
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Last checked")
                    Text(updater.lastChecked.map { $0.formatted(.relative(presentation: .named)) }
                         ?? String(localized: "Not yet", comment: "Settings › Updates: no update check has happened"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let version = updater.readyVersion {
                LabeledContent {
                    Button("Restart to Update") { updater.installReadyUpdate() }
                } label: {
                    Text("Greece \(version) is ready to install", comment: "Settings › Updates; the argument is a version such as 1.2.0")
                }
            } else if let status = updater.status {
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("Updates")
        } footer: {
            Text("Greece looks for new versions in its GitHub releases. Every update is signed, and Greece checks the signature before installing it.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
