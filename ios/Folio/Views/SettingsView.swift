import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("liveActivities") private var liveActivities = true
    @State private var settings: ServerSettings?
    @State private var editing: SourceDraft?
    @State private var movingToServer = false
    @State private var movingToDevice = false
    @State private var confirmSignOut = false
    @State private var confirmClearDownloads = false
    @State private var downloadBytes: Int64 = 0
    @State private var iCloud = UserDefaults.standard.string(forKey: CloudSync.modeKey) == "icloud"
    @State private var syncing = false

    private var serverAddress: String {
        guard let url = model.api?.base, let host = url.host else { return "" }
        if let port = url.port { return "\(host):\(port)" }
        return host
    }

    var body: some View {
        Form {
            Section("Libraries") {
                ForEach(model.sources) { s in
                    Button { editing = SourceDraft(s) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name).foregroundStyle(.primary)
                            Text(s.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            if let e = s.error { Text(e).font(.caption).foregroundStyle(.red) }
                        }
                    }
                }
                .onDelete { idx in
                    let ids = idx.compactMap { model.sources.indices.contains($0) ? model.sources[$0].id : nil }
                    Task { for id in ids { _ = try? await model.api?.send("/api/sources/\(id)", method: "DELETE", as: OK.self) }; await model.refresh() }
                }
                Button { editing = SourceDraft() } label: { Label("Add library", systemImage: "plus") }
            }
            Section("Appearance") {
                Picker("Theme", selection: $appearance) { Text("Dark").tag("dark"); Text("Light").tag("light"); Text("System").tag("system") }.pickerStyle(.segmented)
                Toggle("Live Activity while reading", isOn: $liveActivities)
            }
            if let s = Binding($settings) {
                Section("Goals") {
                    Stepper("Daily goal: \(s.wrappedValue.dailyGoalMinutes) min", value: s.dailyGoalMinutes, in: 5...240, step: 5)
                    Stepper("Books per year: \(s.wrappedValue.yearlyGoalBooks)", value: s.yearlyGoalBooks, in: 1...365)
                }
                Section {
                    Picker("When I open a book", selection: s.recapMode) { Text("Ask me").tag("ask"); Text("Show automatically").tag("auto"); Text("Never").tag("off") }
                    Stepper("Only after a break of \(Int(s.wrappedValue.recapMinBreakHours))h", value: s.recapMinBreakHours, in: 0...72)
                    NavigationLink {
                        AIProviderView(ai: s.wrappedValue.ai ?? AISettings()) { ai in await saveAI(ai) }
                    } label: {
                        LabeledContent("AI provider", value: s.wrappedValue.aiReady == true ? providerName(s.wrappedValue.ai?.provider) : "Not set up")
                    }
                } header: { Text("Story so far") } footer: {
                    Text("Recaps only use the pages you've already read." + (model.isLocal ? " On this device, Folio calls your AI provider directly with your own key." : ""))
                }
            }
            Section("Storage") {
                LabeledContent("Downloaded books", value: ByteCountFormatter.string(fromByteCount: downloadBytes, countStyle: .file))
                if downloadBytes > 0 {
                    Button("Remove downloaded books", role: .destructive) { confirmClearDownloads = true }
                }
                Button("Clear cover cache") {
                    ImageCache.shared.clear()
                    APIClient.clearImageCache()
                }
            }
            if model.isLocal {
                Section {
                    Toggle("Sync with iCloud", isOn: $iCloud).disabled(!CloudSync.signedIn && !iCloud)
                        .onChange(of: iCloud) { _, on in Task { await model.setSync(iCloud: on) } }
                    if iCloud {
                        Button { syncing = true; Task { await LocalBackend.shared.pullIfNeeded(force: true); await model.refresh(); syncing = false } } label: {
                            HStack { Text("Sync now"); Spacer(); if syncing { ProgressView() } else if let d = CloudSync.lastSync { Text(d, format: .relative(presentation: .named)).foregroundStyle(.secondary) } }
                        }
                    }
                } header: { Text("Sync") } footer: {
                    Text(!CloudSync.signedIn ? "Sign in to iCloud in the Settings app to sync between your devices."
                         : iCloud ? "Progress, highlights, stats, goals and your library list sync through your iCloud account. Library passwords and AI keys sync through iCloud Keychain."
                         : "Everything stays on this device.")
                }
                Section {
                    Button("Move to a Folio server…") { movingToServer = true }
                    Button("Change setup", role: .destructive) { confirmSignOut = true }
                } header: { Text("Folio server") } footer: {
                    Text("Run Folio on your own server to read in a web browser too. Moving copies your libraries, progress, highlights and stats there; nothing is deleted from this device.")
                }
            } else {
                Section {
                    LabeledContent("Address", value: serverAddress)
                    Button("Move to this device…") { movingToDevice = true }
                    Button("Sign out", role: .destructive) { confirmSignOut = true }
                } header: { Text("Server") } footer: {
                    Text("Moving to this device copies your libraries, progress, highlights and stats from the server so you can keep reading without running a server.")
                }
            }
            Section { } footer: {
                let ver = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
                let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
                Text(build.isEmpty ? "Folio \(ver)" : "Folio \(ver) (\(build))").frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Settings")
        .task(id: model.api?.base.absoluteString) {
            settings = nil
            settings = try? await model.api?.send("/api/settings")
            iCloud = UserDefaults.standard.string(forKey: CloudSync.modeKey) == "icloud"
            downloadBytes = APIClient.downloadedStorageBytes()
        }
        .onAppear { downloadBytes = APIClient.downloadedStorageBytes() }
        .onChange(of: settings?.dailyGoalMinutes) { old, new in if old != nil && old != new { save() } }
        .onChange(of: settings?.yearlyGoalBooks) { old, new in if old != nil && old != new { save() } }
        .onChange(of: settings?.recapMode) { old, new in if old != nil && old != new { save() } }
        .onChange(of: settings?.recapMinBreakHours) { old, new in if old != nil && old != new { save() } }
        .sheet(item: $editing) { SourceEditor(draft: $0) }
        .sheet(isPresented: $movingToServer) { MoveToServerView() }
        .sheet(isPresented: $movingToDevice) { MoveToDeviceView() }
        .confirmationDialog(model.isLocal ? "Change setup?" : "Sign out of \(serverAddress)?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button(model.isLocal ? "Change setup" : "Sign out", role: .destructive) { model.signOut() }
        } message: {
            Text(model.isLocal ? "Your on-device libraries and reading history stay on this device." : "You can sign back in or switch to on-device mode anytime.")
        }
        .confirmationDialog("Remove all downloaded books?", isPresented: $confirmClearDownloads, titleVisibility: .visible) {
            Button("Remove downloads", role: .destructive) {
                APIClient.clearDownloadedBooks()
                downloadBytes = APIClient.downloadedStorageBytes()
            }
        } message: {
            Text("Your progress, highlights and stats won't be affected. Books will re-download when you open them.")
        }
    }

    func providerName(_ p: String?) -> String { ["gemini": "Gemini", "ollama": "Ollama", "openai": "OpenAI-compatible"][p ?? ""] ?? "Ready" }

    func saveAI(_ ai: AISettings) async {
        guard let api = model.api else { return }
        struct Patch: Encodable { let ai: AISettings }
        if let s: ServerSettings = try? await api.send("/api/settings", method: "PUT", body: Patch(ai: ai)) { settings = s }
    }

    func save() {
        guard let s = settings, let api = model.api else { return }
        struct Patch: Encodable { let dailyGoalMinutes: Int; let yearlyGoalBooks: Int; let recapMode: String; let recapMinBreakHours: Double }
        Task { _ = try? await api.send("/api/settings", method: "PUT", body: Patch(dailyGoalMinutes: s.dailyGoalMinutes, yearlyGoalBooks: s.yearlyGoalBooks, recapMode: s.recapMode, recapMinBreakHours: s.recapMinBreakHours), as: ServerSettings.self) }
    }
}

struct SourceDraft: Identifiable, Encodable {
    var id = UUID().uuidString
    var sourceId: Int?
    var name = ""; var type = "calibre-web"; var url = ""; var username = ""; var password = ""
    init() {}
    init(_ s: Source) { sourceId = s.id; name = s.name; type = s.type; url = s.url; username = s.username ?? ""; password = s.hasPassword == true ? "••••••" : "" }
    enum CodingKeys: String, CodingKey { case name, type, url, username, password }
}

struct SourceEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var draft: SourceDraft
    @State private var status: String?
    @State private var statusOK = false
    @State private var busy = false
    private var trimmedURL: String { draft.url.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $draft.name)
                Picker("Server", selection: $draft.type) {
                    Text("Calibre-Web").tag("calibre-web"); Text("Calibre").tag("calibre"); Text("Komga").tag("komga"); Text("Kavita").tag("kavita"); Text("Audiobookshelf").tag("audiobookshelf"); Text("Other OPDS").tag("generic")
                }
                Section {
                    TextField(draft.type == "audiobookshelf" ? "Server URL" : "OPDS URL", text: $draft.url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if draft.type == "audiobookshelf" {
                        SecureField("API token", text: $draft.password)
                    } else if draft.type != "kavita" {
                        TextField("Username", text: $draft.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField(draft.type == "komga" ? "Password or API key" : "Password", text: $draft.password)
                    }
                } footer: { Text(draft.type == "audiobookshelf" ? "Your Audiobookshelf address, and an API token from Settings → Users → your user." : draft.type == "kavita" ? "Paste the OPDS URL from Kavita → Settings → Account; it already includes your API key." : draft.type == "komga" ? "Usually https://komga.example.com/opds/v1.2/catalog" : "Usually https://books.example.com/opds") }
                Section {
                    Button { Task { await test() } } label: {
                        HStack { Text("Test connection"); Spacer(); if busy { ProgressView() } }
                    }.disabled(trimmedURL.isEmpty || busy)
                }
                if let status { Section { Text(status).font(.footnote).foregroundStyle(statusOK ? .green : .red) } }
            }
            .navigationTitle(draft.sourceId == nil ? "Add library" : "Edit library")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { await save() } }.disabled(trimmedURL.isEmpty || busy) }
            }
        }
    }
    func test() async {
        guard let api = model.api else { return }
        busy = true; status = nil; defer { busy = false }
        struct Req: Encodable { let id: Int?; let name, type, url, username, password: String }
        struct Res: Decodable { let title: String?; let entries: Int? }
        do {
            let r: Res = try await api.send("/api/sources/test", method: "POST", body: Req(id: draft.sourceId, name: draft.name, type: draft.type, url: trimmedURL, username: draft.username, password: draft.password))
            statusOK = true
            let label = (r.title?.isEmpty == false ? r.title : nil) ?? "Connected"
            status = "\(label) (\(r.entries ?? 0) entries)"
        } catch { statusOK = false; status = error.localizedDescription }
    }
    func save() async {
        guard let api = model.api else { return }
        busy = true; status = nil; defer { busy = false }
        var body = draft; body.url = trimmedURL
        do {
            if let id = draft.sourceId { _ = try await api.send("/api/sources/\(id)", method: "PUT", body: body, as: Source.self) }
            else { _ = try await api.send("/api/sources", method: "POST", body: body, as: Source.self) }
            await model.refresh(force: true); dismiss()
        } catch { statusOK = false; status = error.localizedDescription }
    }
}

/// AI provider for "Story so far", character lists and the dictionary fallback.
struct AIProviderView: View {
    @State var ai: AISettings
    let save: (AISettings) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false

    var body: some View {
        Form {
            Picker("Provider", selection: $ai.provider) {
                Text("None").tag(""); Text("Google Gemini").tag("gemini"); Text("Ollama").tag("ollama"); Text("OpenAI-compatible").tag("openai")
            }
            switch ai.provider {
            case "gemini":
                Section {
                    SecureField("API key", text: $ai.geminiKey)
                    TextField("Model", text: $ai.geminiModel).textInputAutocapitalization(.never).autocorrectionDisabled()
                } footer: { Text("Get a key at aistudio.google.com. Flash-Lite models cost a fraction of a cent per recap.") }
            case "ollama":
                Section {
                    TextField("http://homeserver:11434", text: $ai.ollamaUrl).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Model", text: $ai.ollamaModel).textInputAutocapitalization(.never).autocorrectionDisabled()
                } footer: { Text("Runs on your own hardware. The phone needs to reach it (same network, or over a VPN).") }
            case "openai":
                Section {
                    TextField("Base URL", text: $ai.openaiBase).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("API key", text: $ai.openaiKey)
                    TextField("Model", text: $ai.openaiModel).textInputAutocapitalization(.never).autocorrectionDisabled()
                } footer: { Text("Any OpenAI-compatible endpoint: OpenAI, OpenRouter, LM Studio, vLLM…") }
            default:
                Section { } footer: { Text("Without a provider, Folio still works; recaps and character lists stay hidden.") }
            }
        }
        .navigationTitle("AI provider")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button { busy = true; Task { await save(ai); busy = false; dismiss() } } label: { if busy { ProgressView() } else { Text("Save") } }
            }
        }
    }
}

/// Copies on-device data to a Folio server and switches the app to it.
struct MoveToServerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var server = ""
    @State private var password = ""
    @State private var status: String?
    @State private var error: String?
    @State private var report: AppModel.MigrationReport?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                if let report {
                    Section(report.switched ? "Done" : "Migration incomplete") {
                        LabeledContent("Libraries", value: "\(report.libraries)")
                        LabeledContent("Books", value: "\(report.books)")
                        LabeledContent("Reading sessions", value: "\(report.sessions)")
                        LabeledContent("Highlights and bookmarks", value: "\(report.annotations)")
                        if !report.switched {
                            Text("Couldn't copy your libraries to the server, so Folio stayed in on-device mode.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if !report.problems.isEmpty { Section("Couldn't copy") { ForEach(report.problems, id: \.self) { Text($0).font(.footnote) } } }
                } else {
                    Section {
                        TextField("folio.example.com", text: $server).textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Password (if you set one)", text: $password)
                    } footer: {
                        Text("Your libraries (with their passwords), books, progress, highlights, reading history and goals are copied to the server, and Folio switches to it. Libraries the server already has are matched by address.")
                    }
                    if let status { Section { HStack { ProgressView(); Text(status).font(.footnote) } } }
                    if let error { Section { Text(error).font(.footnote).foregroundStyle(.red) } }
                }
            }
            .navigationTitle("Move to a server")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(busy)
            .toolbar {
                if report == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
                    ToolbarItem(placement: .confirmationAction) { Button("Move") { Task { await move() } }.disabled(server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy) }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
    }

    func move() async {
        busy = true; error = nil; status = "Connecting…"
        defer { busy = false; status = nil }
        do {
            let client = try await model.serverClient(server: server, password: password)
            report = await model.moveToServer(client) { s in status = s }
        } catch { self.error = error.localizedDescription }
    }
}

/// Copies data from the connected Folio server into on-device storage and switches to standalone mode.
struct MoveToDeviceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var iCloud = CloudSync.signedIn
    @State private var status: String?
    @State private var error: String?
    @State private var report: AppModel.MigrationReport?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                if let report {
                    Section("Done") {
                        LabeledContent("Libraries", value: "\(report.libraries)")
                        LabeledContent("Books", value: "\(report.books)")
                        LabeledContent("Reading sessions", value: "\(report.sessions)")
                        LabeledContent("Highlights and bookmarks", value: "\(report.annotations)")
                    }
                    if !report.problems.isEmpty { Section("Couldn't copy") { ForEach(report.problems, id: \.self) { Text($0).font(.footnote) } } }
                } else {
                    Section {
                        Toggle("Sync with iCloud", isOn: $iCloud).disabled(!CloudSync.signedIn)
                    } footer: {
                        Text("Your libraries, books, progress, highlights, reading history and goals are copied from your Folio server to this device, and Folio switches to on-device mode. Nothing is deleted from your server.")
                    }
                    if let status { Section { HStack { ProgressView(); Text(status).font(.footnote) } } }
                    if let error { Section { Text(error).font(.footnote).foregroundStyle(.red) } }
                }
            }
            .navigationTitle("Move to this device")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(busy)
            .toolbar {
                if report == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
                    ToolbarItem(placement: .confirmationAction) { Button("Move") { Task { await move() } }.disabled(busy) }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
    }

    func move() async {
        busy = true; error = nil; status = "Preparing…"
        defer { busy = false; status = nil }
        do {
            report = try await model.moveToDevice(iCloud: iCloud && CloudSync.signedIn) { s in status = s }
        } catch { self.error = error.localizedDescription }
    }
}
