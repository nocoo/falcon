import FalconCore
import SwiftUI

struct ConnectionsView: View {
    @Bindable var model: WorkspaceModel
    let service: DecisionService?
    @State private var editor: ConnectionEditorPresentation?
    @State private var checking: UpstreamProfile?
    @State private var confirmTest = false
    @State private var isTesting = false
    @State private var pendingSelection: UpstreamProfile?
    @State private var confirmSelection = false
    @State private var isSelecting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FalconTheme.Space.section) {
                PageHeading(title: "Connections", subtitle: "Connect to TypeSafe, Falcon relay, or Raven.") {
                    Button {
                        editor = ConnectionEditorPresentation(profile: nil)
                    } label: {
                        Label("Add connection", systemImage: "plus")
                    }.buttonStyle(FalconButtonStyle(prominent: true)).disabled(
                        model.isPreview || isTesting || isSelecting)
                }
                if model.profiles.isEmpty {
                    Surface(inset: FalconTheme.Space.page) {
                        VStack(alignment: .leading, spacing: FalconTheme.Space.medium) {
                            Image(systemName: "arrow.up.right.square").font(FalconTheme.featureSymbol).foregroundStyle(
                                FalconTheme.accent)
                            Text("Connect your first decision provider").font(FalconTheme.sectionTitle)
                            Text(
                                "Add a TypeSafe key, Falcon relay token, or Raven key, "
                                    + "then create a local key for each agent. "
                                    + "Several sources can share this connection."
                            ).foregroundStyle(FalconTheme.secondary).lineSpacing(FalconTheme.Space.small)
                            Button("Add connection") { editor = ConnectionEditorPresentation(profile: nil) }
                                .buttonStyle(FalconButtonStyle(prominent: true))
                        }.frame(maxWidth: 540, alignment: .leading)
                    }
                }
                if !model.profiles.isEmpty && model.activeProfileID == nil {
                    Label("Select a connection before sending requests.", systemImage: "exclamationmark.circle")
                        .foregroundStyle(FalconTheme.warning)
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: FalconTheme.Space.medium) {
                    ForEach(model.profiles) { profile in
                        Surface(inset: FalconTheme.Space.large) {
                            VStack(alignment: .leading, spacing: FalconTheme.Space.medium) {
                                HStack(alignment: .top, spacing: FalconTheme.Space.medium) {
                                    Image(systemName: "arrow.up.right.square").font(FalconTheme.symbol).foregroundStyle(
                                        FalconTheme.accent
                                    ).frame(
                                        width: FalconTheme.Layout.profileAvatar,
                                        height: FalconTheme.Layout.profileAvatar
                                    ).background(
                                        FalconTheme.accentWash,
                                        in: RoundedRectangle(cornerRadius: FalconTheme.Radius.control))
                                    VStack(alignment: .leading, spacing: FalconTheme.Space.regular) {
                                        HStack(spacing: FalconTheme.Space.compact) {
                                            Text(profile.name).font(FalconTheme.sectionTitle)
                                            Pill(
                                                text: profile.enabled ? "Enabled" : "Disabled",
                                                color: profile.enabled ? FalconTheme.success : FalconTheme.tertiary)
                                            if model.activeProfileID == profile.id {
                                                Pill(
                                                    text: "Active", color: FalconTheme.accent,
                                                    symbol: "checkmark.circle.fill")
                                            }
                                        }
                                        Text(profile.baseURL).font(FalconTheme.mono).foregroundStyle(
                                            FalconTheme.secondary
                                        ).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                        HStack(spacing: FalconTheme.Space.medium) {
                                            DecisionHoverCard(accessibilityLabel: "Provider and default model") {
                                                Label("Decision", systemImage: "cpu").foregroundStyle(
                                                    FalconTheme.accent)
                                            } content: {
                                                DecisionMetadataCard(
                                                    provider: profile.provider, modelLabel: "Default model",
                                                    model: profile.defaultModel)
                                            }
                                            Text("Revision \(profile.revision)")
                                        }.font(FalconTheme.footnote).foregroundStyle(FalconTheme.tertiary)
                                    }
                                    Spacer()
                                }
                                HStack {
                                    Button(model.activeProfileID == profile.id ? "Selected" : "Use connection") {
                                        pendingSelection = profile
                                        confirmSelection = true
                                    }.buttonStyle(FalconButtonStyle(selected: model.activeProfileID == profile.id))
                                        .disabled(
                                            model.isPreview || !profile.enabled || model.activeProfileID == profile.id
                                                || isTesting || isSelecting)
                                    Spacer()
                                    Button("Test…") {
                                        checking = profile
                                        confirmTest = true
                                    }.buttonStyle(FalconButtonStyle()).disabled(
                                        model.isPreview || !profile.enabled || model.activeProfileID != profile.id
                                            || isTesting || isSelecting || service == nil)
                                    Button("Edit") { editor = ConnectionEditorPresentation(profile: profile) }
                                        .buttonStyle(FalconButtonStyle()).disabled(
                                            model.isPreview || isTesting || isSelecting)
                                }
                            }
                        }
                    }
                }
                Label(
                    "Credentials stay in ~/.config/falcon/credentials.json, accessible only to your macOS user.",
                    systemImage: "lock.shield"
                ).font(FalconTheme.detail).foregroundStyle(FalconTheme.secondary)
            }.padding(FalconTheme.Space.page).frame(maxWidth: .infinity, alignment: .topLeading)
        }.sheet(item: $editor) { ConnectionEditor(model: model, profile: $0.profile) }.confirmationDialog(
            "Send a test decision?", isPresented: $confirmTest, titleVisibility: .visible
        ) {
            Button("Send test decision") {
                guard let checking, let service else { return }
                Task {
                    isTesting = true
                    await model.testConnection(profileID: checking.id, service: service)
                    isTesting = false
                }
            }
        } message: {
            Text(
                "Falcon sends one fixed synthetic input to \(checking?.name ?? "this connection"). This uses your upstream account and may incur usage. The complete result is recorded in Decisions."
            )
        }.confirmationDialog("Switch connection?", isPresented: $confirmSelection, titleVisibility: .visible) {
            Button("Switch connection") { Task { await selectConnection() } }
        } message: {
            Text(
                "New requests from every source will use \(pendingSelection?.name ?? "this connection"). In-flight requests keep their original connection. Model IDs are not changed."
            )
        }.onAppear {
            if model.isPreview, CommandLine.arguments.contains("--connection-editor") {
                editor = ConnectionEditorPresentation(
                    profile: CommandLine.arguments.contains("--edit-connection") ? model.profiles.first : nil)
            }
        }
    }

    private func selectConnection() async {
        guard let pendingSelection, let configuration = model.configuration else { return }
        isSelecting = true
        defer { isSelecting = false }
        do {
            try await configuration.selectProfile(pendingSelection.id)
            await model.refresh()
        } catch { model.errorMessage = error.localizedDescription }
    }
}

private struct ConnectionEditorPresentation: Identifiable {
    let id = UUID()
    let profile: UpstreamProfile?
}

private struct ConnectionEditor: View {
    let model: WorkspaceModel
    let profile: UpstreamProfile?
    @State private var provider: UpstreamProvider = .typeSafe
    @State private var name = "TypeSafe"
    @State private var baseURL = "https://api.typesafe.ai"
    @State private var defaultModel = "jev-latest"
    @State private var key = ""
    @State private var enabled = true
    @State private var saving = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: FalconTheme.Space.section) {
            Text(profile == nil ? "Add connection" : "Edit connection").font(FalconTheme.title).tracking(
                FalconTheme.titleTracking)
            VStack(alignment: .leading, spacing: FalconTheme.Space.regular) {
                Text("Provider").font(FalconTheme.label)
                Picker("Provider", selection: $provider) {
                    Text("TypeSafe / Falcon relay").tag(UpstreamProvider.typeSafe)
                    Text("Raven").tag(UpstreamProvider.raven)
                }.pickerStyle(.segmented).labelsHidden()
                Text("Name").font(FalconTheme.label)
                TextField("Name", text: $name)
                HStack {
                    Text("API root · HTTPS or 127.0.0.1 HTTP").font(FalconTheme.label)
                    Spacer()
                    if provider == .typeSafe {
                        Button("Direct") { selectEndpoint("https://api.typesafe.ai", name: "TypeSafe") }.buttonStyle(
                            FalconButtonStyle())
                        Button("Falcon relay") { selectEndpoint("https://falcon.hexly.ai", name: "Falcon relay") }
                            .buttonStyle(FalconButtonStyle())
                    } else {
                        Button("Local Raven") { selectEndpoint("http://127.0.0.1:7024", name: "Raven") }.buttonStyle(
                            FalconButtonStyle())
                    }
                }
                TextField("Base API", text: $baseURL)
                Text("Default model · MCP & connection test").font(FalconTheme.label)
                TextField("Default model", text: $defaultModel)
                Text(profile == nil ? "Bearer credential" : "Replace Bearer credential").font(FalconTheme.label)
                SecureField("Upstream Bearer credential", text: $key)
                Toggle("Enabled", isOn: $enabled)
            }.textFieldStyle(.roundedBorder)
            VStack(alignment: .leading, spacing: FalconTheme.Space.compact) {
                Text("POST \(baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/v1/systemone")
                Text("GET \(baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/v1/models")
            }.font(FalconTheme.monoSmall).foregroundStyle(FalconTheme.secondary).textSelection(.enabled).fixedSize(
                horizontal: false, vertical: true)
            Text(
                profile == nil
                    ? "Use the key issued for this provider. Raven also supports a remote HTTPS API root. "
                        + "Credentials are saved in ~/.config/falcon/credentials.json. No automatic fallback."
                    : "Leave the credential empty to keep it. A new provider or target requires its own credential. "
                        + "Changes apply to new requests."
            ).font(FalconTheme.detail).foregroundStyle(FalconTheme.secondary).lineSpacing(FalconTheme.Space.small)
            if let error { Text(error).foregroundStyle(FalconTheme.danger).font(FalconTheme.detail) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(FalconButtonStyle())
                Button(saving ? "Saving…" : "Save connection") { Task { await save() } }.buttonStyle(
                    FalconButtonStyle(prominent: true)
                ).keyboardShortcut(.defaultAction).disabled(
                    saving || name.trimmingCharacters(in: .whitespaces).isEmpty || baseURL.isEmpty
                        || (profile == nil && key.isEmpty))
            }
        }.padding(FalconTheme.Space.sheet).frame(width: FalconTheme.Layout.sheetWidth).background(FalconTheme.canvas)
            .foregroundStyle(FalconTheme.ink).onAppear {
                if let profile {
                    provider = profile.provider
                    name = profile.name
                    baseURL = profile.baseURL
                    defaultModel = profile.defaultModel
                    enabled = profile.enabled
                }
            }.onChange(of: provider) { old, new in
                guard old != new else { return }
                key = ""
                if profile == nil {
                    name = new == .raven ? "Raven" : "TypeSafe"
                    baseURL = new == .raven ? "http://127.0.0.1:7024" : "https://api.typesafe.ai"
                    defaultModel = new == .raven ? "microsoft-decision-1" : "jev-latest"
                }
            }
    }

    private func selectEndpoint(_ endpoint: String, name: String) {
        if baseURL != endpoint { key = "" }
        baseURL = endpoint
        if profile == nil { self.name = name }
    }

    private func save() async {
        guard let configuration = model.configuration else { return }
        saving = true
        defer { saving = false }
        do {
            var value = profile ?? UpstreamProfile(name: name)
            value.provider = provider
            value.name = name
            value.baseURL = baseURL
            value.defaultModel = defaultModel
            value.enabled = enabled
            _ = try await configuration.saveProfile(value, apiKey: key.isEmpty ? nil : key)
            key = ""
            await model.refresh(reset: true)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
