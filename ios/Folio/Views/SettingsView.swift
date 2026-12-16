import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("appearance") private var appearance = "dark"
    @AppStorage("liveActivities") private var liveActivities = true
    @State private var settings: ServerSettings?
    @State private var editing: SourceDraft?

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
                .onDelete { idx in Task { for i in idx { _ = try? await model.api?.send("/api/sources/\(model.sources[i].id)", method: "DELETE", as: OK.self) }; await model.refresh() } }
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
                    LabeledContent("AI provider", value: s.wrappedValue.aiReady == true ? "Ready" : "Not set up (configure on the web)")
                } header: { Text("Story so far") } footer: { Text("Recaps only use the pages you've already read.") }
            }
            Section("Server") {
                LabeledContent("Address", value: model.api?.base.host ?? "")
                Button("Sign out", role: .destructive) { model.signOut() }
            }
            Section { } footer: { Text("Folio \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").frame(maxWidth: .infinity) }
        }
        .navigationTitle("Settings")
        .task { settings = try? await model.api?.send("/api/settings") }
        .onChange(of: settings?.dailyGoalMinutes) { save() }
        .onChange(of: settings?.yearlyGoalBooks) { save() }
        .onChange(of: settings?.recapMode) { save() }
        .onChange(of: settings?.recapMinBreakHours) { save() }
        .sheet(item: $editing) { SourceEditor(draft: $0) }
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
    @State private var busy = false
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
                if let status { Section { Text(status).font(.footnote) } }
            }
            .navigationTitle(draft.sourceId == nil ? "Add library" : "Edit library")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { await save() } }.disabled(draft.url.isEmpty || busy) }
            }
        }
    }
    func save() async {
        guard let api = model.api else { return }
        busy = true; defer { busy = false }
        do {
            if let id = draft.sourceId { _ = try await api.send("/api/sources/\(id)", method: "PUT", body: draft, as: Source.self) }
            else { _ = try await api.send("/api/sources", method: "POST", body: draft, as: Source.self) }
            await model.refresh(force: true); dismiss()
        } catch { status = error.localizedDescription }
    }
}
