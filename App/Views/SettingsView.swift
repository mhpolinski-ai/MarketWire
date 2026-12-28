import SwiftUI
import UniformTypeIdentifiers
import MarketWireCore
#if os(macOS)
import ServiceManagement
#endif

struct SettingsView: View {
    @State private var choosingFolder = false
    @State private var syncError: String?
    @State private var feedName = ""
    @State private var feedURL = ""
    @State private var feedError: String?
    @State private var contact = ""
    #if os(macOS)
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    #endif
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    private func bind<T>(_ k: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(get: { model.prefs[keyPath: k] }, set: { v in model.updatePrefs { $0[keyPath: k] = v } })
    }

    var body: some View {
        Form {
            if AppEnvironment.containerURL == nil {
                Section { Text("Signing problem: the App Group is missing, so widgets cannot read your data. In Xcode, select your team for both targets and install again.").foregroundStyle(theme.negative) }
            }
            Section {
                ForEach(APIProvider.allCases) { KeyRow(provider: $0) }
            } header: { Text("Data keys") } footer: { Text("Keys are free. They are stored in this device's Keychain and are never synchronized, so enter them once on each device.") }
            Section {
                TextField("Contact email for SEC data", text: $contact).autocorrectionDisabled()
                    #if os(iOS)
                    .keyboardType(.emailAddress).textInputAutocapitalization(.never)
                    #endif
                    .onSubmit(saveContact)
                Button("Save Contact", action: saveContact).disabled(contact.trimmingCharacters(in: .whitespaces) == model.device.secContact)
            } footer: { Text("Optional. The SEC requires automated requests to carry a contact address. It is sent only to sec.gov, and without it SEC news and filings stay off.") }
            Section("Appearance") {
                Picker("Theme", selection: bind(\.theme)) { ForEach(ThemeID.allCases) { Text("\($0.name): \($0.detail)").tag($0) } }
                Picker("Mode", selection: bind(\.appearance)) { ForEach(AppearanceMode.allCases) { Text($0.name).tag($0) } }
            }
            Section {
                Picker("Index prices", selection: bind(\.indexMode)) { ForEach(IndexMode.allCases) { Text($0.name).tag($0) } }
                Picker("Refresh while open", selection: bind(\.refreshSeconds)) { Text("Every minute").tag(60); Text("Every 2 minutes").tag(120); Text("Every 5 minutes").tag(300) }
                #if os(macOS)
                Toggle("Open at login", isOn: $atLogin).onChange(of: atLogin) { _, on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                    catch { atLogin = SMAppService.mainApp.status == .enabled }
                }
                #endif
            } header: { Text("Data") } footer: { Text("Stock and fund prices also stream between refreshes while the app is open and the market is trading.") }
            syncSection
            Section {
                ForEach(FeedCatalog.publishers + ["Reuters"], id: \.self) { p in
                    Toggle(p, isOn: Binding(get: { !model.prefs.mutedPublishers.contains(p) }, set: { on in model.updatePrefs { if on { $0.mutedPublishers.remove(p) } else { $0.mutedPublishers.insert(p) } } }))
                }
            } header: { Text("News sources") } footer: { Text("Reuters has no public feed. Its headlines arrive through Finnhub when Finnhub carries them.") }
            Section {
                ForEach(model.prefs.customFeeds) { f in VStack(alignment: .leading) { Text(f.name); Text(f.url).font(.caption).foregroundStyle(theme.secondary).lineLimit(1) } }
                    .onDelete { idx in model.updatePrefs { $0.customFeeds.remove(atOffsets: idx) } }
                TextField("Name", text: $feedName)
                TextField("https://", text: $feedURL).autocorrectionDisabled()
                    #if os(iOS)
                    .keyboardType(.URL).textInputAutocapitalization(.never)
                    #endif
                if let feedError { Text(feedError).font(.footnote).foregroundStyle(theme.negative) }
                Button("Add Feed", action: addFeed).disabled(feedName.isEmpty || feedURL.isEmpty)
            } header: { Text("Investor relations and other feeds") } footer: { Text("Add the RSS address from any company's investor relations page. Swipe left on a feed to remove it.") }
            Section("Source status") {
                if model.snapshot.issues.isEmpty { Text("All sources are working.").foregroundStyle(theme.secondary) }
                ForEach(model.snapshot.issues) { i in VStack(alignment: .leading, spacing: 2) { Text(i.source).font(.subheadline.weight(.semibold)); Text(i.message).font(.footnote).foregroundStyle(theme.secondary) } }
            }
            RelaySection()
            Section("About") {
                Text("MarketWire is a personal project. It is not affiliated with or endorsed by any publisher, bank or data provider named in it. Data may be delayed or wrong. Nothing here is investment advice.").font(.footnote).foregroundStyle(theme.secondary)
                Text("This product uses the FRED API but is not endorsed or certified by the Federal Reserve Bank of St. Louis.").font(.footnote).foregroundStyle(theme.secondary)
            }
        }
        .formStyle(.grouped).scrollContentBackground(.hidden).background(theme.background)
        .onAppear { contact = model.device.secContact }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { r in
            do { try model.sync.chooseFolder(try r.get()); syncError = nil; Task { await model.syncNow() } }
            catch { syncError = "That folder could not be used. Choose another one." }
        }
    }

    private var syncSection: some View {
        Section {
            if model.sync.isCloud { LabeledContent("Method", value: "iCloud") }
            else {
                LabeledContent("Folder", value: model.sync.folderName ?? "Not chosen")
                Button(model.sync.hasFolder ? "Change Folder" : "Choose iCloud Drive Folder") { choosingFolder = true }
                if model.sync.hasFolder { Button("Stop Syncing on This Device", role: .destructive) { model.sync.disconnectFolder(); Task { await model.syncNow() } } }
            }
            switch model.syncStatus {
            case .off: EmptyView()
            case .ok(let d): LabeledContent("Last sync", value: Fmt.stamp(d))
            case .failed(let m): Text(m).font(.footnote).foregroundStyle(theme.negative)
            }
            if let syncError { Text(syncError).font(.footnote).foregroundStyle(theme.negative) }
            Button("Sync Now") { Task { await model.syncNow() } }.disabled(!model.sync.isCloud && !model.sync.hasFolder)
        } header: { Text("Sync") } footer: {
            if !model.sync.isCloud { Text("Choose the same iCloud Drive folder on your Mac and iPhone. Your watchlist, preferences and saved articles then stay matched.") }
        }
    }

    private func saveContact() {
        let c = contact.trimmingCharacters(in: .whitespaces)
        model.updateDevice { $0.secContact = c }
        Task { await model.credentialsChanged() }
    }
    private func addFeed() {
        let u = feedURL.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: u), url.scheme == "https", url.host != nil else { feedError = "Enter a full address that starts with https."; return }
        guard !model.prefs.customFeeds.contains(where: { $0.url == u }) else { feedError = "That feed is already added."; return }
        model.updatePrefs { $0.customFeeds.append(CustomFeed(name: feedName.trimmingCharacters(in: .whitespaces), url: u)) }
        feedName = ""; feedURL = ""; feedError = nil
    }
}

struct KeyRow: View {
    let provider: APIProvider
    @State private var text = ""
    @State private var saved = false
    @State private var state: String?
    @State private var failed = false
    @State private var checking = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(provider.name).font(.body.weight(.semibold))
                Spacer()
                Text(saved ? "Saved" : provider.isRequired ? "Needed" : "Optional").font(.caption.weight(.semibold)).foregroundStyle(saved ? theme.positive : theme.secondary)
            }
            Text(provider.purpose).font(.caption).foregroundStyle(theme.secondary)
            SecureField(saved ? "Replace key" : "Paste key", text: $text).onSubmit(save)
            HStack(spacing: 16) {
                Button("Save and Test", action: save).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || checking)
                Link("Get Free Key", destination: provider.signupURL)
                if saved { Button("Remove", role: .destructive) { store(nil); state = nil } }
                if checking { ProgressView().controlSize(.small) }
            }
            .font(.footnote).buttonStyle(.borderless)
            if let state { Text(state).font(.footnote).foregroundStyle(failed ? theme.negative : theme.positive) }
        }
        .padding(.vertical, 4)
        .onAppear { saved = KeychainStore().key(for: provider) != nil }
    }

    private func store(_ k: String?) {
        do { try KeychainStore().set(k, for: provider); saved = k != nil; Task { await model.credentialsChanged() } }
        catch { failed = true; state = (error as? DataError)?.errorDescription ?? "The key could not be saved." }
    }
    private func save() {
        let k = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        failed = false; state = nil
        store(k)
        guard !failed else { return }
        text = ""; checking = true
        Task {
            switch await model.service.test(provider) {
            case .success: failed = false; state = "Working."
            case .failure(let e): failed = true; state = e.errorDescription
            }
            checking = false
        }
    }
}

struct RelaySection: View {
    @State private var url = ""
    @State private var secret = ""
    @State private var message: String?
    @State private var failed = false
    @State private var busy = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme

    var body: some View {
        Section {
            TextField("Relay address (https)", text: $url).autocorrectionDisabled()
                #if os(iOS)
                .keyboardType(.URL).textInputAutocapitalization(.never)
                #endif
            SecureField("Relay secret", text: $secret)
            HStack(spacing: 16) {
                Button(model.device.relayDelivers ? "Update" : "Connect", action: connect).disabled(url.isEmpty || busy)
                if model.device.relayDelivers { Button("Disconnect", role: .destructive) { model.updateDevice { $0.relayDelivers = false }; message = nil } }
            }
            .buttonStyle(.borderless)
            if let message { Text(message).font(.footnote).foregroundStyle(failed ? theme.negative : theme.positive) }
        } header: { Text("Push relay (optional)") } footer: {
            Text(AppEnvironment.isPaidTier ? "A free Cloudflare Worker that checks the market while your devices sleep and sends Apple push notifications. See Backend/README.md."
                 : "A free Cloudflare Worker that checks the market while your devices sleep. With a free Apple account it delivers through the ntfy app. See Backend/README.md.")
        }
        .onAppear { url = model.device.relayURL }
    }

    private func connect() {
        busy = true; message = nil
        model.updateDevice { $0.relayURL = url.trimmingCharacters(in: .whitespaces) }
        Task {
            do {
                if !secret.isEmpty { try KeychainStore().setValue(secret, PushRelay.secretAccount); secret = "" }
                try await model.connectRelay()
                failed = false; message = "Connected. The relay now sends price, news and briefing alerts."
            } catch { failed = true; message = (error as? DataError)?.errorDescription ?? "The relay could not be reached." }
            busy = false
        }
    }
}
