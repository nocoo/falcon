import FalconCore
import SwiftUI

struct DecisionHoverCard<Label: View, Content: View>: View {
    let accessibilityLabel: String
    @ViewBuilder var label: Label
    @ViewBuilder var content: Content
    @State private var presented = false
    @State private var pinned = false
    @State private var triggerHovered = false
    @State private var cardHovered = false
    @State private var closeTask: Task<Void, Never>?

    var body: some View {
        Button {
            closeTask?.cancel()
            pinned.toggle()
            presented = pinned
        } label: {
            label
        }.buttonStyle(.plain).accessibilityLabel(accessibilityLabel).accessibilityHint("Show decision details").popover(
            isPresented: $presented, arrowEdge: .bottom
        ) { content.contentShape(Rectangle()).onHover { hover($0, card: true) } }.onHover { hover($0, card: false) }
            .onChange(of: presented) { _, visible in
                if !visible {
                    pinned = false
                    cardHovered = false
                }
            }.onDisappear { closeTask?.cancel() }
    }

    private func hover(_ hovering: Bool, card: Bool) {
        if card { cardHovered = hovering } else { triggerHovered = hovering }
        closeTask?.cancel()
        if triggerHovered || cardHovered {
            presented = true
        } else if !pinned {
            closeTask = Task {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                if !triggerHovered && !cardHovered && !pinned { presented = false }
            }
        }
    }
}

struct DecisionCard<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: FalconTheme.Space.medium) {
            HStack(spacing: FalconTheme.Space.regular) {
                Image(systemName: "cpu").font(FalconTheme.sectionTitle).foregroundStyle(FalconTheme.accent).frame(
                    width: FalconTheme.Layout.avatar, height: FalconTheme.Layout.avatar
                ).background(FalconTheme.accentWash, in: RoundedRectangle(cornerRadius: FalconTheme.Radius.control))
                VStack(alignment: .leading, spacing: FalconTheme.Space.micro) {
                    Text(title).font(FalconTheme.sectionTitle)
                    Text(subtitle).font(FalconTheme.detail).foregroundStyle(FalconTheme.secondary)
                }
            }
            Divider().overlay(FalconTheme.line)
            content
        }.padding(FalconTheme.Space.medium).frame(width: FalconTheme.Layout.decisionCardWidth, alignment: .leading)
            .foregroundStyle(FalconTheme.ink).background(FalconTheme.reader)
    }
}

struct DecisionCardRow: View {
    let title: String
    let value: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: FalconTheme.Space.compact) {
            Text(title).font(FalconTheme.caption).foregroundStyle(FalconTheme.secondary).frame(
                width: FalconTheme.Layout.decisionCardLabelWidth, alignment: .leading)
            Text(value).font(FalconTheme.mono).lineLimit(4).truncationMode(.middle).textSelection(.enabled).fixedSize(
                horizontal: false, vertical: true
            ).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DecisionMetadataCard: View {
    let provider: UpstreamProvider?
    let modelLabel: String
    let model: String?
    var resolvedModel: String?
    var showResolved = false
    var connection: String?
    var available = true

    var body: some View {
        DecisionCard(title: "Decision", subtitle: "Provider & model") {
            VStack(alignment: .leading, spacing: FalconTheme.Space.regular) {
                DecisionCardRow(title: "Provider", value: providerName)
                DecisionCardRow(title: modelLabel, value: model ?? (available ? "Not recorded" : "Not yet available"))
                if showResolved { DecisionCardRow(title: "Resolved model", value: resolvedModel ?? "Not reported") }
                if let connection { DecisionCardRow(title: "Connection", value: connection) }
            }
        }
    }

    private var providerName: String {
        guard available else { return "Not yet available" }
        switch provider {
        case .typeSafe: return "TypeSafe"
        case .raven: return "Raven"
        case nil: return "Not recorded"
        }
    }
}
