import SwiftUI
import UniformTypeIdentifiers

/// The launcher, as the original Horizon launcher looks (launcher/: the mark and Horizon at the
/// top left, the pages as pills at the top right, numbered rows), sized for an iPhone in
/// landscape. The pages are Play, Nearby, Mods, What's new and Settings.
struct LauncherView: View {
    enum Page: String, CaseIterable {
        case play, nearby, mods, news, settings
        var title: String {
            switch self {
            case .play: return "Play"
            case .nearby: return "Nearby"
            case .mods: return "Mods"
            case .news: return "What's new"
            case .settings: return "Settings"
            }
        }
    }

    @EnvironmentObject var hub: LauncherHub
    @EnvironmentObject var account: AccountStore
    @StateObject private var nearby = NearbyCoordinator()
    @StateObject private var news = NewsStore()

    private var model: LauncherModel { hub.active }
    private var controls: ControlLayout { model.controls }

    @State private var page: Page = .play
    @State private var showAccount = false
    @State private var showSignIn = false
    @State private var showControls = false
    @State private var showGameFiles = false
    @State private var showFrameRate = false
    @State private var picking = false

    var body: some View {
        ZStack {
            HZ.page.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                Group {
                    switch page {
                    case .play: PlayPage(mods: model.mods, page: $page, showAccount: $showAccount,
                                         showControls: $showControls, showGameFiles: $showGameFiles,
                                         picking: $picking)
                    case .nearby: NearbyPage(model: model).environmentObject(nearby)
                    case .mods: ModsPage(mods: model.mods)
                    case .news: NewsPage(news: news)
                    case .settings: SettingsPage(showAccount: $showAccount, showControls: $showControls,
                                                 showGameFiles: $showGameFiles, picking: $picking)
                    }
                }
                .environmentObject(model)
                .environmentObject(model.settings)
                .environmentObject(model.gameFiles)
                .environmentObject(model.controls)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .preferredColorScheme(.dark)
        .tint(HZ.accent)
        .sheet(isPresented: $showAccount) {
            AccountSheet(showSignIn: $showSignIn)
                .presentationDetents([.large])
        }
        .sheet(isPresented: $showSignIn) { SignInView().presentationDetents([.large]) }
        .sheet(isPresented: $showGameFiles) {
            GameFilesView().environmentObject(model.gameFiles).presentationDetents([.large])
        }
        .sheet(isPresented: $showFrameRate) {
            FrameRatePrompt().environmentObject(model.settings).presentationDetents([.medium])
        }
        .fullScreenCover(isPresented: $showControls) {
            ZStack {
                LauncherBackdrop()
                ControlEditorView(onDone: { showControls = false })
                    .environmentObject(controls).environmentObject(model.settings)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { model.importResources(from: url) }
        }
        .onAppear {
            model.refreshWorlds()
            model.mods.loadInstalled()
            promptFrameRateIfNeeded()
        }
    }

    /// The 120/60 question appears once per launcher, and only on a display that can present 120 Hz.
    private func promptFrameRateIfNeeded() {
        if model.settings.frameRateDecision.shouldAsk {
            showFrameRate = true
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            HorizonMark(size: 16)
            Text("IZON")
                .font(HZ.sans(14, .medium))
                .foregroundStyle(HZ.ink)
            Spacer(minLength: 12)
            HStack(spacing: 2) {
                ForEach(Page.allCases, id: \.self) { p in
                    Button {
                        guard page != p else { return }
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(.easeOut(duration: 0.15)) { page = p }
                    } label: {
                        Text(p.title)
                            .font(HZ.sans(14, .medium))
                            .foregroundStyle(page == p ? HZ.ink : HZ.muted)
                            .padding(.horizontal, 16).frame(minHeight: 38)
                            .background(page == p ? HZ.pill : .clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .glassPill(tint: HZ.page.opacity(0.25))
            .padding(3)
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }
}

/// The page's scroll and margins: the original's 64 px gutter, narrower for a phone.
struct PageScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 24)
                .padding(.top, 14)
                .padding(.bottom, 24)
                .frame(maxWidth: 880, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
    }
}

/// The original's footer: the launcher's version in mono capitals, and its link.
struct Footer: View {
    var body: some View {
        HStack {
            Text("LAUNCHER \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
            Spacer()
            Link("GITHUB", destination: URL(string: "https://github.com/100ihrsmedmc/Izon-launcher")!)
                .foregroundStyle(HZ.muted)
        }
        .font(HZ.mono(11))
        .kerning(0.6)
        .foregroundStyle(HZ.faint)
        .padding(.top, 18)
    }
}

// MARK: - Play

struct PlayPage: View {
    @EnvironmentObject var model: LauncherModel
    @EnvironmentObject var account: AccountStore
    @EnvironmentObject var discord: DiscordStore
    @ObservedObject var mods: ModsStore
    @Binding var page: LauncherView.Page
    @Binding var showAccount: Bool
    @Binding var showControls: Bool
    @Binding var showGameFiles: Bool
    @Binding var picking: Bool
    @State private var world: String?
    @State private var showOptimization = false
    @State private var showAssistant = false
    @State private var showDiscord = false

    var body: some View {
        PageScroll {
            Eyebrow(text: "\(model.profile.kind.title) · Minecraft 26.3",
                    status: model.resourcesReady ? "Done" : "Files needed",
                    statusColor: model.resourcesReady ? HZ.ready : HZ.warn)
            Text(model.profile.kind.title)
                .font(HZ.sans(44, .medium)).foregroundStyle(HZ.ink)
                .padding(.top, 10)
            Text(model.profile.kind.introduction)
                .font(HZ.sans(14)).foregroundStyle(HZ.muted).lineSpacing(3)
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.top, 8)

            HStack(spacing: 8) {
                worldMenu
                Spacer()
                Button { model.play(world: world) } label: {
                    Text("Play").frame(minWidth: 96)
                }
                .buttonStyle(HZButton(kind: .accent))
                .disabled(!model.canPlay)
            }
            .padding(.top, 20)
            .padding(.bottom, 12)

            HStack(spacing: 10) {
                Button {
                    _ = model.autoOptimize()
                    showOptimization = true
                } label: {
                    Text("Auto Optimize My Device")
                }
                .buttonStyle(HZButton(kind: .pill))
                if !model.noAI {
                    Button { showAssistant = true } label: {
                        Text("AI Optimize FPS")
                    }
                    .buttonStyle(HZButton(kind: .pill))
                }
                Spacer()
            }
            .padding(.bottom, 10)

            if let status = model.status {
                Text(status).font(HZ.sans(12)).foregroundStyle(HZ.danger).padding(.bottom, 10)
            } else if !model.canPlay {
                Text(account.hasAccount ? "Import the game files to play." : "Sign in to play.")
                    .font(HZ.sans(12)).foregroundStyle(HZ.muted).padding(.bottom, 10)
            }
            if let summary = model.optimizationMessage {
                Text(summary).font(HZ.sans(11)).foregroundStyle(HZ.ready)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
            }

            Hairline()
            NumberedRow(number: 1, title: "Game files",
                        detail: model.resourcesReady ? "Ready for Minecraft 26.3" :
                            "Not found. It needs the .local/horizon-client/26.3 folder from horizon-prepare.",
                        detailColor: model.resourcesReady ? HZ.muted : HZ.warn) {
                if model.importing { ProgressView() } else {
                    HStack(spacing: 4) {
                        Button("Download…") { showGameFiles = true }.buttonStyle(HZButton(kind: .text))
                        Button(model.resourcesReady ? "Replace…" : "Import…") { picking = true }
                            .buttonStyle(HZButton(kind: model.resourcesReady ? .text : .pill))
                    }
                }
            }
            NumberedRow(number: 2, title: "Playing as", detail: playingAs) {
                Button("Account…") { showAccount = true }.buttonStyle(HZButton(kind: account.hasAccount ? .text : .pill))
            }
            NumberedRow(number: 3, title: "Frame rate", detail: frameRateLine) {
                FrameRateControl()
            }
            NumberedRow(number: 4, title: "Device optimization",
                        detail: model.settings.prefs.optimized
                            ? model.settings.prefs.optimizationSummary
                            : "Detect this device's GPU, memory and display, then apply settings for it.") {
                HStack(spacing: 4) {
                    Button("Details") { showOptimization = true }
                        .buttonStyle(HZButton(kind: .text))
                        .disabled(model.optimizationPlan == nil && !model.settings.prefs.optimized)
                    if model.canRestoreOptimization {
                        Button("Restore") { _ = model.restoreOptimization() }
                            .buttonStyle(HZButton(kind: .text))
                    }
                }
            }
            NumberedRow(number: 5, title: "Controls", detail: "Buttons, a stick and a virtual mouse for the menus") {
                Button("Editor…") { showControls = true }.buttonStyle(HZButton(kind: .text))
            }
            NumberedRow(number: 6, title: "Mods", detail: modsLine) {
                Button("Open") { page = .mods }.buttonStyle(HZButton(kind: .text))
            }
            NumberedRow(number: 7, title: "Nearby multiplayer",
                        detail: "Play with people in the same room, with or without a router.") {
                Button("Open") { page = .nearby }.buttonStyle(HZButton(kind: .text))
            }
            NumberedRow(number: 8, title: "Discord", detail: discordDetail) {
                Button(discord.isLinked ? "Account…" : "Link…") { showDiscord = true }
                    .buttonStyle(HZButton(kind: .text))
            }

            Wordmark()
            Footer()
        }
        .onAppear { world = model.settings.lastWorld.isEmpty ? nil : model.settings.lastWorld }
        .sheet(isPresented: $showOptimization) {
            if let plan = model.optimizationPlan {
                OptimizationSheet(plan: plan).environmentObject(model)
            } else {
                OptimizationSheet(plan: OptimizationPlanner.plan(OptimizationInput(
                    facts: DeviceProbe.current(), prefs: model.settings.prefs.graphicsPrefs,
                    graphics: GraphicsFile.values(at: model.profile.graphicsFile), shaderPack: "")))
                .environmentObject(model)
            }
        }
        .sheet(isPresented: $showAssistant) {
            AssistantSheet().environmentObject(model)
        }
        .sheet(isPresented: $showDiscord) {
            DiscordSheet().environmentObject(discord).presentationDetents([.large])
        }
    }

    private var discordDetail: String {
        if let user = discord.user { return "@\(user.username) · linked" }
        return discord.configured ? "Link your Discord account." : "Discord is not configured in this build."
    }

    private var frameRateLine: String {
        let decision = model.settings.frameRateDecision
        if let limitation = decision.limitation { return limitation }
        return "\(model.settings.effectiveTargetFps) FPS · display \(decision.maxRefresh) Hz"
    }

    /// The original's version pill, here the world Play opens.
    private var worldMenu: some View {
        Menu {
            Button("Main menu") { world = nil }
            if !model.worlds.isEmpty {
                Divider()
                ForEach(model.worlds, id: \.self) { name in
                    Button(name) { world = name }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(world ?? "Main menu").font(HZ.mono(13)).foregroundStyle(HZ.ink).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(HZ.muted)
            }
            .padding(.horizontal, 14).frame(minHeight: 40)
            .glassPill(tint: HZ.page.opacity(0.2), interactive: true)
        }
    }

    private var playingAs: String {
        switch account.state {
        case .local(let name): return "\(name) · local: online servers need a Microsoft account"
        case .signedIn(let name): return "\(name) · Microsoft"
        default: return "Not signed in"
        }
    }

    private var modsLine: String {
        var parts = mods.builtIn.isEmpty ? [] : ["Rust mods: \(mods.builtIn.count)"]
        parts += ModKind.allCases.compactMap { kind -> String? in
            let n = mods.count(kind)
            return n > 0 ? "\(kind.title): \(n)" : nil
        }
        return parts.isEmpty ? "Nothing installed" : parts.joined(separator: " · ")
    }
}

/// The giant faded wordmark under the Play page.
struct Wordmark: View {
    var body: some View {
        Text("izon")
            .font(HZ.sans(132, .medium))
            .foregroundStyle(Color.white.opacity(0.035))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(height: 110, alignment: .top)
            .clipped()
            .padding(.top, 28)
            .accessibilityHidden(true)
    }
}

// MARK: - Mods

struct ModsPage: View {
    enum Tab: Hashable { case installed, horizon, modrinth }

    @ObservedObject var mods: ModsStore
    @State private var tab: Tab = .installed
    @State private var kind: ModKind = .mod
    @State private var query = ""

    var body: some View {
        PageScroll {
            PageHead(title: "Mods",
                     subtitle: "Mods, resource packs and shaders from Horizon's registry and Modrinth. Only what works on an iPhone: mods without code.")
            HStack(spacing: 10) {
                Segmented(options: [(Tab.installed, "In game"), (Tab.horizon, "Horizon"), (Tab.modrinth, "Modrinth")],
                          selection: $tab)
                Spacer()
            }
            .padding(.top, 18)

            if tab != .installed {
                HStack(spacing: 10) {
                    Segmented(options: kinds.map { ($0, $0.title) }, selection: $kind)
                    searchField
                }
                .padding(.top, 10)
            }

            if let message = mods.message {
                Text(message).font(HZ.sans(12)).foregroundStyle(HZ.accentText).padding(.top, 12)
            }

            Group {
                switch tab {
                case .installed: installedList
                case .horizon: horizonList
                case .modrinth: modrinthList
                }
            }
            .padding(.top, 14)
            Footer()
        }
        .task { await mods.loadRegistry() }
        .onChange(of: tab) { _, new in
            if new == .modrinth && kind == .mod { kind = .resourcepack }
            refresh()
        }
        .onChange(of: kind) { _, _ in refresh() }
        .onAppear { mods.loadSwitches() }
        .onChange(of: query) { _, _ in if tab == .modrinth { refresh() } }
    }

    /// Modrinth's mods are Java's (Fabric, Forge): they don't run here.
    private var kinds: [ModKind] { tab == .modrinth ? [.resourcepack, .shader] : ModKind.allCases }

    private func refresh() {
        if tab == .modrinth { mods.search(query, kind: kind) }
        if tab == .installed { mods.loadInstalled() }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(HZ.faint)
            TextField("", text: $query, prompt: Text("Search").foregroundStyle(HZ.faint))
                .font(HZ.sans(13)).foregroundStyle(HZ.ink)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search)
        }
        .padding(.horizontal, 12).frame(minHeight: 34)
        .background(HZ.pill, in: Capsule())
        .frame(maxWidth: 260)
    }

    private var horizonList: some View {
        let items = mods.registry.filter { $0.kind == kind && matches($0) }
        return VStack(alignment: .leading, spacing: 0) {
            if mods.loadingRegistry && mods.registry.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            } else if let error = mods.registryError, mods.registry.isEmpty {
                Note(text: error, color: HZ.danger)
                Button("Retry") { Task { await mods.loadRegistry() } }
                    .buttonStyle(HZButton(kind: .pill)).padding(.top, 8)
            } else {
                if let notice = mods.registryNotice {
                    Note(text: notice, color: HZ.danger)
                    Button("Retry") { Task { await mods.loadRegistry() } }
                        .buttonStyle(HZButton(kind: .pill)).padding(.bottom, 8)
                }
                if items.isEmpty {
                    Note(text: "Horizon's registry has no \(kind == .mod ? "mods" : kind == .shader ? "shaders" : "resource packs") for this game yet.")
                } else {
                    Hairline()
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, item in itemRow(i + 1, item) }
                }
                registryFootnote
            }
        }
    }

    /// What the registry holds and what this build leaves out, so a short list is not a mystery.
    private var registryFootnote: some View {
        let counts = ModKind.allCases.map { kind in
            "\(mods.registry.filter { $0.kind == kind }.count) \(kind.title.lowercased())"
        }
        let skipped = mods.registrySkipped
            .filter { $0.value > 0 }
            .sorted { $0.key < $1.key }
            .map { "\($0.value) \(skippedLabel($0.key))" }
            .joined(separator: ", ")
        var text = "Horizon's registry: " + counts.joined(separator: ", ") + "."
        if !skipped.isEmpty { text += " Left out: \(skipped)." }
        if let source = mods.registrySource { text += " \(source.label)." }
        return Text(text).font(HZ.sans(11)).foregroundStyle(HZ.faint)
            .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
    }

    private func skippedLabel(_ key: String) -> String {
        switch key {
        case "native-mod": return "native mods (compiled into the game, not installable here)"
        case "modpack": return "modpacks"
        case "datapack": return "data packs"
        case "invalid": return "entries with an invalid field"
        case "revoked": return "taken down"
        default:
            if key.hasSuffix("-no-version") {
                return "\(key.dropLast("-no-version".count)) entries this build can't use"
            }
            return key
        }
    }

    private var modrinthList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if mods.searching && mods.modrinthHits.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            } else if let error = mods.modrinthError {
                Note(text: error, color: HZ.danger)
            } else if mods.modrinthHits.isEmpty {
                Note(text: "Nothing found.")
            } else {
                Hairline()
                ForEach(Array(mods.modrinthHits.enumerated()), id: \.element.id) { i, item in itemRow(i + 1, item) }
            }
        }
        .onAppear { if mods.modrinthHits.isEmpty { refresh() } }
    }

    private var installedList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !mods.builtIn.isEmpty {
                Eyebrow(text: "Rust mods in the game", status: "\(mods.builtIn.count)", statusColor: HZ.accentText)
                    .padding(.bottom, 8)
                HStack(spacing: 16) {
                    Button("Enable all") { mods.setNative(on: true) }.buttonStyle(HZButton(kind: .text))
                    Button("Disable all") { mods.setNative(on: false) }.buttonStyle(HZButton(kind: .text))
                    Spacer()
                }
                .padding(.bottom, 8)
                Hairline()
                ForEach(Array(mods.builtIn.enumerated()), id: \.element.id) { i, mod in
                    NumberedRow(number: i + 1, title: mod.id,
                                detail: "\(mod.version) · \(mods.nativeOn(mod.id) ? "on" : "off")") {
                        HZToggle(isOn: Binding(get: { mods.nativeOn(mod.id) },
                                               set: { mods.setSwitch(mod.id, on: $0) }))
                    }
                }
                Text("Rust mods are compiled into the game: a disabled one does nothing. Their settings: in game, Options → Mods.")
                    .font(HZ.sans(12)).foregroundStyle(HZ.faint).padding(.top, 8)
                Eyebrow(text: "Files", status: "\(mods.installed.count)", statusColor: HZ.accentText)
                    .padding(.top, 22).padding(.bottom, 8)
            }
            if mods.installed.isEmpty {
                Note(text: "Nothing installed yet. The files live in Files: Horizon → game → horizon-mods, resourcepacks, shaderpacks.")
            } else {
                Hairline()
                ForEach(Array(mods.installed.enumerated()), id: \.element.id) { i, mod in
                    NumberedRow(number: i + 1, title: mod.name, detail: fileDetail(mod)) {
                        HStack(spacing: 14) {
                            if let id = mods.contentID(mod) {
                                HZToggle(isOn: Binding(get: { mods.contentOn(id) },
                                                       set: { mods.setSwitch(id, on: $0) }))
                            }
                            Button("Delete") { mods.remove(mod) }.buttonStyle(HZButton(kind: .text))
                        }
                    }
                }
            }
        }
    }

    private func fileDetail(_ mod: InstalledMod) -> String {
        if mods.contentID(mod) != nil { return "\(mod.kind.title) · \(mod.file)" }
        let where_ = mod.kind == .shader ? "Options → Shaders" : mod.kind == .resourcepack ? "Options → Resource Packs" : "Options → Mods"
        return "\(mod.kind.title) · turned on in game: \(where_)"
    }

    private func matches(_ item: ModItem) -> Bool {
        query.isEmpty || item.name.localizedCaseInsensitiveContains(query)
            || item.summary.localizedCaseInsensitiveContains(query)
    }

    private func itemRow(_ n: Int, _ item: ModItem) -> some View {
        HStack(spacing: 0) {
            Text(String(format: "%02d", n)).font(HZ.mono(11)).foregroundStyle(HZ.faint)
                .frame(width: 44, alignment: .leading)
            ModIcon(url: item.icon).padding(.trailing, 12)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(HZ.sans(14, .medium)).foregroundStyle(HZ.ink).lineLimit(1)
                Text(item.summary).font(HZ.sans(12)).foregroundStyle(HZ.muted).lineLimit(2)
                Text(byline(item)).font(HZ.mono(10)).foregroundStyle(HZ.faint).lineLimit(1)
            }
            Spacer(minLength: 16)
            if mods.busy.contains(item.id) {
                ProgressView()
            } else if mods.isInstalled(item) {
                Text("INSTALLED").font(HZ.mono(11)).foregroundStyle(HZ.accentText)
            } else {
                Button("Install") { mods.install(item) }.buttonStyle(HZButton(kind: .pill))
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(HZ.rule).frame(height: 1) }
    }

    private func byline(_ item: ModItem) -> String {
        var parts: [String] = []
        if !item.author.isEmpty { parts.append(item.author) }
        if item.downloads > 0 { parts.append("\(item.downloads.formatted(.number.notation(.compactName))) downloads") }
        return parts.joined(separator: " · ")
    }
}

/// A project's icon, or a plain tile while it loads.
struct ModIcon: View {
    var url: URL?

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().interpolation(.none).scaledToFill()
        } placeholder: {
            HZ.pill
        }
        .frame(width: 36, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// A line of text in place of a list.
struct Note: View {
    var text: String
    var color: Color = HZ.muted

    var body: some View {
        Text(text).font(HZ.sans(13)).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 12)
    }
}

// MARK: - What's new

struct NewsPage: View {
    @ObservedObject var news: NewsStore

    var body: some View {
        PageScroll {
            PageHead(title: "What's new", subtitle: "What changed in each release of the port.")
                .padding(.bottom, 18)
            if news.loading && news.releases.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            } else if let error = news.error, news.releases.isEmpty {
                Note(text: error, color: HZ.danger)
                Button("Retry") { Task { await news.load() } }.buttonStyle(HZButton(kind: .pill))
            } else {
                Hairline()
                ForEach(news.releases) { release in
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow(text: release.tag,
                                status: release.date?.formatted(date: .long, time: .omitted),
                                statusColor: HZ.muted)
                        Text(release.name).font(HZ.sans(22, .medium)).foregroundStyle(HZ.ink)
                        Text(markdown(release.body)).font(HZ.sans(13)).foregroundStyle(HZ.muted)
                            .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                            .tint(HZ.accentText)
                    }
                    .padding(.vertical, 16)
                    .overlay(alignment: .bottom) { Rectangle().fill(HZ.rule).frame(height: 1) }
                }
                Link("All releases on GitHub", destination: NewsStore.page)
                    .font(HZ.sans(13, .medium)).foregroundStyle(HZ.accentText).padding(.top, 14)
            }
            Footer()
        }
        .task { if news.releases.isEmpty { await news.load() } }
    }

    /// Release notes are Markdown: headings become plain bold lines, the rest keeps its links.
    private func markdown(_ text: String) -> AttributedString {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        let cleaned = lines.map { line -> String in
            var l = String(line)
            if l.hasPrefix("#") { l = "**" + l.drop(while: { $0 == "#" || $0 == " " }) + "**" }
            if l.hasPrefix("- ") { l = "•  " + l.dropFirst(2) }
            if l == "---" { l = "" }
            return l
        }.joined(separator: "\n")
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: cleaned, options: options)) ?? AttributedString(text)
    }
}

// MARK: - Settings

struct SettingsPage: View {
    @EnvironmentObject var model: LauncherModel
    @EnvironmentObject var account: AccountStore
    @EnvironmentObject var settings: LauncherSettings
    @EnvironmentObject var discord: DiscordStore
    @Binding var showAccount: Bool
    @Binding var showControls: Bool
    @Binding var showGameFiles: Bool
    @Binding var picking: Bool
    @State private var showDiscord = false

    var body: some View {
        PageScroll {
            PageHead(title: "Settings",
                     subtitle: "Account, controls and game files. Graphics are in the game: Esc → Options → Horizon Graphics.")
                .padding(.bottom, 18)
            Hairline()
            NumberedRow(number: 1, title: "Account", detail: accountLine) {
                Button("Account…") { showAccount = true }.buttonStyle(HZButton(kind: .text))
            }
            sliderRow(2, "Render distance",
                      "\(Int(settings.renderDistance)) chunks of the \(LauncherSettings.memoryRenderDistance) the phone's memory can hold.",
                      value: $settings.renderDistance,
                      range: 2...Double(LauncherSettings.memoryRenderDistance), step: 1)
            sliderRow(3, "Look sensitivity", "How fast a swipe turns.",
                      value: $settings.sensitivity, range: 0.05...1)
            sliderRow(4, "Button size", "\(Int(settings.controlScale * 100)) %",
                      value: $settings.controlScale, range: 0.6...1.6)
            sliderRow(5, "Button opacity", "\(Int(settings.controlOpacity * 100)) %",
                      value: $settings.controlOpacity, range: 0.2...1)
            sliderRow(6, "Cursor speed", "How fast a drag moves the menus' cursor.",
                      value: $settings.cursorSpeed, range: 0.5...3)
            sliderRow(7, "Cursor size", "\(Int(settings.cursorScale * 100)) %",
                      value: $settings.cursorScale, range: 1...3)
            toggleRow(8, "Performance mode",
                      "The world draws at 75% resolution and rises to 100% while frames hold.",
                      isOn: $settings.performanceMode)
            NumberedRow(number: 9, title: "Frame generation",
                        detail: "Not available on iOS: FSR 3.1 needs its own present thread, and the game's Metal layer belongs to the frame loop. The game's Graphics screen explains the same.")
            toggleRow(10, "Heat guard",
                      "A hot phone: render distance drops to 6 or 4 chunks for a while.",
                      isOn: $settings.thermalGuard)
            NumberedRow(number: 11, title: "Control layout", detail: "Move them, resize them, add your own buttons.") {
                Button("Editor…") { showControls = true }.buttonStyle(HZButton(kind: .text))
            }
            NumberedRow(number: 12, title: "Game files",
                        detail: model.resourcesReady ? "Ready for Minecraft 26.3" : "Not found",
                        detailColor: model.resourcesReady ? HZ.muted : HZ.warn) {
                HStack(spacing: 4) {
                    Button("Download…") { showGameFiles = true }.buttonStyle(HZButton(kind: .text))
                    Button(model.resourcesReady ? "Replace…" : "Import…") { picking = true }
                        .buttonStyle(HZButton(kind: .text))
                }
            }
            NumberedRow(number: 13, title: "Game folder",
                        detail: "Worlds, mods and logs: Files → On My iPhone → IZON.")
            NumberedRow(number: 14, title: "Frame rate",
                        detail: "\(settings.effectiveTargetFps) FPS · display \(settings.frameRateDecision.maxRefresh) Hz") {
                FrameRateControl()
            }
            NumberedRow(number: 15, title: "Auto Optimize My Device",
                        detail: settings.prefs.optimized
                            ? settings.prefs.optimizationSummary
                            : "Detect the GPU, memory and display, then apply settings for this device.") {
                HStack(spacing: 4) {
                    Button("Optimize") { _ = model.autoOptimize() }.buttonStyle(HZButton(kind: .text))
                    if model.canRestoreOptimization {
                        Button("Restore") { _ = model.restoreOptimization() }.buttonStyle(HZButton(kind: .text))
                    }
                }
            }
            NumberedRow(number: 16, title: "AI assistant",
                        detail: model.noAI ? "Off: the AI Optimize FPS button is hidden." : "On: on-device analysis, only while its sheet is open.") {
                HZToggle(isOn: Binding(get: { !model.noAI }, set: { model.setNoAI(!$0) }))
            }
            NumberedRow(number: 17, title: "Nearby name", detail: "What other devices see: \(model.nearbyName)") {
                TextField("", text: $settings.prefs.nearbyName, prompt: Text("Name").foregroundStyle(HZ.faint))
                    .font(HZ.sans(13)).foregroundStyle(HZ.ink)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { settings.save() }
                    .padding(.horizontal, 12).frame(width: 150, height: 32)
                    .background(HZ.pill, in: Capsule())
            }
            NumberedRow(number: 18, title: "Discord",
                        detail: discord.isLinked ? "Linked as @\(discord.user?.username ?? "")" : "Not linked") {
                Button("Open…") { showDiscord = true }.buttonStyle(HZButton(kind: .text))
            }
            NumberedRow(number: 19, title: "Prepare service",
                        detail: model.prepareServiceStatus
                            ?? "Optional: a horizon-prepare service you run. Empty means Download + Import.") {
                HStack(spacing: 6) {
                    TextField("https://…", text: $settings.prepareService)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .frame(width: 190)
                    Button("Test") { Task { await model.testPrepareService() } }
                        .buttonStyle(HZButton(kind: .text))
                }
            }
            Footer()
        }
        .onDisappear { settings.save() }
        .onChange(of: settings.prefs.renderDistance) { _, _ in settings.save() }
        .onChange(of: settings.prefs.prepareService) { _, _ in settings.save() }
        .sheet(isPresented: $showDiscord) {
            DiscordSheet().environmentObject(discord).presentationDetents([.large])
        }
    }

    private var accountLine: String {
        switch account.state {
        case .local(let name): return "\(name) · local"
        case .signedIn(let name): return "\(name) · Microsoft"
        default: return "Not signed in"
        }
    }

    private func toggleRow(_ n: Int, _ title: String, _ detail: String, isOn: Binding<Bool>) -> some View {
        NumberedRow(number: n, title: title, detail: detail) {
            HZToggle(isOn: Binding(get: { isOn.wrappedValue },
                                   set: { isOn.wrappedValue = $0; settings.save(); settings.applyGraphics(force: true) }))
        }
    }

    private func sliderRow(_ n: Int, _ title: String, _ detail: String, value: Binding<Double>,
                           range: ClosedRange<Double>, step: Double? = nil) -> some View {
        NumberedRow(number: n, title: title, detail: detail) {
            Group {
                if let step {
                    Slider(value: value, in: range, step: step, onEditingChanged: { editing in if !editing { settings.save(); settings.applyGraphics(force: true) } })
                } else {
                    Slider(value: value, in: range, onEditingChanged: { editing in if !editing { settings.save(); settings.applyGraphics(force: true) } })
                }
            }
            .frame(width: 200)
        }
    }
}

// MARK: - Account

/// The original's Accounts…: a local nickname, or Microsoft.
struct AccountSheet: View {
    @EnvironmentObject var account: AccountStore
    @Environment(\.dismiss) private var dismiss
    @Binding var showSignIn: Bool
    @State private var localName = ""

    var body: some View {
        ZStack {
            HZ.page.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        PageHead(title: "Account", subtitle: "Who you play as: a local name or a Microsoft account that owns Java Edition.")
                        Button("Done") { dismiss() }.buttonStyle(HZButton(kind: .pill))
                    }
                    .padding(.bottom, 18)
                    Hairline()
                    switch account.state {
                    case .signedIn(let name), .local(let name):
                        NumberedRow(number: 1, title: name, detail: isLocal ? "Local: single player and servers without Microsoft's check" : "Microsoft · Java Edition owned") {
                            Button("Sign out") { account.signOut() }.buttonStyle(HZButton(kind: .text))
                        }
                    case .working:
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20)
                    default:
                        NumberedRow(number: 1, title: "Local", detail: "3–16 characters: A–Z, a–z, 0–9 and _") {
                            HStack(spacing: 8) {
                                TextField("", text: $localName, prompt: Text("Name").foregroundStyle(HZ.faint))
                                    .font(HZ.sans(13)).foregroundStyle(HZ.ink)
                                    .textContentType(.username)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                                    .submitLabel(.go)
                                    .onSubmit { _ = account.signInLocally(name: localName) }
                                    .padding(.horizontal, 12).frame(width: 160, height: 34)
                                    .background(HZ.pill, in: Capsule())
                                Button("Sign in") { _ = account.signInLocally(name: localName) }
                                    .buttonStyle(HZButton(kind: .accent))
                            }
                        }
                        NumberedRow(number: 2, title: "Microsoft",
                                    detail: account.configured ? "For online servers. It needs a purchased Java Edition."
                                        : "Not available in this build: no client ID.",
                                    detailColor: account.configured ? HZ.muted : HZ.warn) {
                            Button("Sign in…") {
                                // One sheet at a time: this one closes, then the code's opens.
                                account.startSignIn()
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { showSignIn = true }
                            }
                                .buttonStyle(HZButton(kind: .pill))
                                .disabled(!account.configured)
                        }
                    }
                    if let e = account.error {
                        Text(e).font(HZ.sans(12)).foregroundStyle(HZ.danger).padding(.top, 10)
                    }
                }
                .padding(24)
                .glassCard(cornerRadius: 28)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var isLocal: Bool {
        if case .local = account.state { return true }
        return false
    }
}

/// The device code to enter at microsoft.com/link.
struct SignInView: View {
    @EnvironmentObject var account: AccountStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var copied = false

    var body: some View {
        ZStack {
            HZ.page.ignoresSafeArea()
            VStack(spacing: 18) {
                HStack {
                    Text("Sign in with Microsoft").font(HZ.sans(20, .medium)).foregroundStyle(HZ.ink)
                    Spacer()
                    Button("Close") { account.cancelSignIn(); dismiss() }.buttonStyle(HZButton(kind: .pill))
                }
                Spacer(minLength: 0)
                switch account.state {
                case .code(let code, let url):
                    Text("Open Microsoft's sign-in page and enter the code:")
                        .font(HZ.sans(14)).foregroundStyle(HZ.muted)
                    Text(code)
                        .font(HZ.mono(34)).foregroundStyle(HZ.ink)
                        .padding(.horizontal, 24).padding(.vertical, 10)
                        .background(HZ.pill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .textSelection(.enabled)
                    Text(url.absoluteString).font(HZ.mono(12)).foregroundStyle(HZ.faint)
                    Text("The code is already copied.").font(HZ.sans(12)).foregroundStyle(HZ.faint)
                    Button(copied ? "Copied" : "Copy the code") {
                        UIPasteboard.general.string = code
                        copied = true
                    }
                    .buttonStyle(HZButton(kind: .pill))
                    Button("Open \(url.host ?? "microsoft.com")") { openURL(url) }
                        .buttonStyle(HZButton(kind: .accent))
                    ProgressView("Waiting for confirmation…").font(HZ.sans(12))
                case .signedIn(let name), .local(let name):
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(HZ.ready)
                    Text("Signed in: \(name)").font(HZ.sans(18, .medium)).foregroundStyle(HZ.ink)
                    Button("Done") { dismiss() }.buttonStyle(HZButton(kind: .accent))
                case .working:
                    ProgressView("Checking the account…").font(HZ.sans(12))
                case .signedOut:
                    if let e = account.error {
                        Text(e).font(HZ.sans(13)).foregroundStyle(HZ.danger).multilineTextAlignment(.center)
                    }
                    Button("Try again") { account.startSignIn() }.buttonStyle(HZButton(kind: .accent))
                }
                Spacer(minLength: 0)
            }
            .padding(24)
        }
        .preferredColorScheme(.dark)
    }
}
