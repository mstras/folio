import SwiftUI

struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @State private var server = UserDefaults.standard.string(forKey: "serverURL") ?? ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            RadialGradient(colors: [Theme.accent.opacity(0.22), .clear], center: .top, startRadius: 0, endRadius: 420).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "book.pages").font(.system(size: 44)).foregroundStyle(Theme.accent)
                Text("Folio").font(Theme.display(40))
                Text("Connect to your Folio server to see your libraries.").foregroundStyle(.secondary).multilineTextAlignment(.center)
                VStack(spacing: 12) {
                    TextField("folio.example.com", text: $server).textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding(14).background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                    SecureField("Password (if you set one)", text: $password)
                        .padding(14).background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                }.padding(.top, 10)
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                Button {
                    busy = true; error = nil
                    Task { do { try await model.connect(server: server, password: password) } catch { self.error = error.localizedDescription }; busy = false }
                } label: {
                    HStack { if busy { ProgressView().tint(.black) }; Text("Connect").bold() }.frame(maxWidth: .infinity).padding(.vertical, 14)
                }
                .background(Theme.accent, in: Capsule()).foregroundStyle(.black).disabled(server.isEmpty || busy)
            }
            .padding(28).frame(maxWidth: 440)
        }
    }
}
