import SwiftUI

/// First run: use Folio on its own (libraries added on the phone) or connect to a Folio server.
struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @State private var step: Step = .choose
    @State private var server = UserDefaults.standard.string(forKey: "serverURL") ?? ""
    @State private var password = ""
    @State private var iCloud = CloudSync.signedIn
    @State private var busy = false
    @State private var error: String?
    @State private var localSummary: (libraries: Int, books: Int) = (0, 0)

    enum Step { case choose, server, device }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            RadialGradient(colors: [Theme.accent.opacity(0.22), .clear], center: .top, startRadius: 0, endRadius: 420).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 18) {
                    FolioMark().frame(width: 72, height: 72)
                    Text("Folio").font(Theme.display(40))
                    switch step {
                    case .choose: choose
                    case .device: device
                    case .server: serverForm
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center) }
                }
                .padding(28).frame(maxWidth: 440)
                .frame(maxWidth: .infinity)
                .animation(.snappy, value: step)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .task { localSummary = await LocalBackend.shared.localSummary() }
    }

    private var hasExistingLocal: Bool { localSummary.libraries > 0 || localSummary.books > 0 }
    private var existingLocalLine: String {
        let libs = "\(localSummary.libraries) \(localSummary.libraries == 1 ? "library" : "libraries")"
        let bks = "\(localSummary.books) \(localSummary.books == 1 ? "book" : "books")"
        return "Your existing on-device library (\(libs), \(bks)) is ready to resume."
    }

    private var choose: some View {
        VStack(spacing: 12) {
            Text("Your OPDS and Audiobookshelf libraries, beautifully.").foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.bottom, 8)
            option(icon: "iphone", title: "Use on this device", detail: hasExistingLocal ? existingLocalLine : "Add your libraries right here. Keep your progress on this device or sync it with iCloud. No server needed.") { step = .device }
            option(icon: "server.rack", title: "Connect to a Folio server", detail: "Use your self-hosted Folio server to sync with the web app and your other devices.") { step = .server }
        }
    }

    private func option(icon: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: icon).font(.title2).foregroundStyle(Theme.accent).frame(width: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary).padding(.top, 4)
            }
            .padding(16).background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    private var device: some View {
        VStack(spacing: 14) {
            Text(hasExistingLocal ? existingLocalLine : "Folio will talk to your libraries directly from this \(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone").").foregroundStyle(.secondary).multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Sync with iCloud", isOn: $iCloud).disabled(!CloudSync.signedIn).tint(Theme.accent)
                Text(CloudSync.signedIn
                     ? "Progress, highlights, stats and your library list follow you to your other devices. Passwords sync through iCloud Keychain."
                     : "Sign in to iCloud in Settings to sync between devices. You can turn this on later.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(16).background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
            primary(hasExistingLocal ? "Resume on this device" : "Get started") { await model.startLocal(iCloud: iCloud && CloudSync.signedIn) }
            back
        }
    }

    private var serverForm: some View {
        VStack(spacing: 12) {
            Text("Connect to your Folio server to see your libraries.").foregroundStyle(.secondary).multilineTextAlignment(.center)
            TextField("folio.example.com", text: $server).textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(14).background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
            SecureField("Password (if you set one)", text: $password)
                .padding(14).background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
            primary("Connect", disabled: server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) { try await model.connect(server: server, password: password) }
            back
        }
    }

    private var back: some View {
        Button("Back") { error = nil; step = .choose }.font(.subheadline).foregroundStyle(.secondary).disabled(busy)
    }

    private func primary(_ title: String, disabled: Bool = false, _ action: @escaping () async throws -> Void) -> some View {
        Button {
            busy = true; error = nil
            Task { do { try await action() } catch { self.error = error.localizedDescription }; busy = false }
        } label: {
            HStack { if busy { ProgressView().tint(.black) }; Text(title).bold() }.frame(maxWidth: .infinity).padding(.vertical, 14)
        }
        .background(Theme.accent, in: Capsule()).foregroundStyle(.black).disabled(disabled || busy)
    }
}
