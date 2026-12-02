import SwiftUI

struct MessagesView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @State private var query = ""
    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var filtered: [SMSDTO] { store.searchMessages(searchTerm) }
    var body: some View {
        CloudPage(title: "") {
            HStack {
                CloudPageHeading(title: "短信", subtitle: "来自你的 SIM 号码").accessibilityIdentifier("messages.title")
                Spacer()
                NavigationLink { ComposeSMSView(store: store) } label: { Image(systemName: "square.and.pencil").font(.system(size: 22)).frame(width: 44, height: 44).accessibilityLabel("新短信") }
            }
            CloudSearchField(title: "搜索姓名、号码或内容", text: $query)
            if filtered.isEmpty {
                if searchTerm.isEmpty {
                    EmptyCloudView(title: "还没有短信", message: "收到的新短信会通过云端推送提醒", symbol: "bubble.left.and.bubble.right")
                    NavigationLink("写新短信") { ComposeSMSView(store: store) }.buttonStyle(PrimaryCloudButton())
                } else {
                    EmptyCloudView(title: "没有匹配的短信", message: "试试其他姓名、号码或关键词", symbol: "magnifyingglass")
                }
            } else {
                CloudCard {
                    ForEach(filtered) { message in
                        NavigationLink { MessageThreadView(store: store, message: message, initialMessageID: searchTerm.isEmpty ? nil : message.id) } label: {
                            HStack(spacing: 12) {
                                CloudAvatar(name: store.displayName(message.peer))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(store.displayName(message.peer)).font(.system(size: 15, weight: .medium)).foregroundStyle(p.text)
                                    Text(message.body).font(.subheadline).foregroundStyle(p.secondary).lineLimit(2)
                                    Text(lineCaption(store, gateway: message.gatewayId, line: message.actualLineId)).font(.caption).foregroundStyle(p.tint).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Text(Date(timeIntervalSince1970: message.occurredAt / 1000), format: .dateTime.month().day()).font(.caption).foregroundStyle(p.subtle)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(p.subtle)
                            }.padding(.vertical, 16)
                        }.buttonStyle(.plain)
                        if message.id != filtered.last?.id { Divider().overlay(p.separator).padding(.leading, 60) }
                    }
                }
            }
        }.toolbar(.hidden, for: .navigationBar)
            .refreshable { await store.refresh() }
    }
}
private struct ConversationScrollMetrics: Equatable {
    let contentHeight: CGFloat
    let visibleBottom: CGFloat
}
struct MessageThreadView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    let message: SMSDTO
    let initialMessageID: String?
    @State private var positionedInitialMessage = false
    init(store: CloudStore, message: SMSDTO, initialMessageID: String? = nil) {
        self.store = store; self.message = message; self.initialMessageID = initialMessageID
    }
    @State private var text = ""
    @State private var expandedMessage: SMSDTO?
    @State private var atLatest = true
    @State private var hasNewMessages = false
    @FocusState private var composerFocused: Bool
    private var threadMessages: [SMSDTO] {
        store.messages.filter { $0.threadId == message.threadId }.sorted { $0.occurredAt < $1.occurredAt }
    }
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(Array(threadMessages.enumerated()), id: \.element.id) { index, item in
                        if index == 0 || !Calendar.current.isDate(
                            Date(timeIntervalSince1970: item.occurredAt / 1000),
                            inSameDayAs: Date(timeIntervalSince1970: threadMessages[index - 1].occurredAt / 1000)) {
                            Text(Date(timeIntervalSince1970: item.occurredAt / 1000), format: .dateTime.year().month().day())
                                .font(.caption).foregroundStyle(p.subtle).padding(.vertical, 8)
                        }
                        messageBubble(item).id(item.id)
                    }
                    Color.clear.frame(height: 1).id("thread.bottom")
                }.padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(initialMessageID == nil ? .bottom : .top, for: .initialOffset)
            .defaultScrollAnchor(atLatest ? .bottom : nil, for: .sizeChanges)
            .onScrollGeometryChange(for: ConversationScrollMetrics.self) { geometry in
                ConversationScrollMetrics(contentHeight: geometry.contentSize.height, visibleBottom: geometry.visibleRect.maxY)
            } action: { previous, current in
                // Content growth must retain the reading position observed before the new message.
                if previous.contentHeight == current.contentHeight {
                    atLatest = current.visibleBottom >= current.contentHeight - 60
                    if atLatest { hasNewMessages = false }
                }
            }
            .onAppear {
                guard !positionedInitialMessage, let initialMessageID,
                      threadMessages.contains(where: { $0.id == initialMessageID }) else { return }
                positionedInitialMessage = true
                atLatest = false
                proxy.scrollTo(initialMessageID, anchor: .center)
            }
            .onChange(of: threadMessages.last?.id) { _, latest in
                guard latest != nil else { return }
                if atLatest { withAnimation { proxy.scrollTo("thread.bottom", anchor: .bottom) } }
                else { hasNewMessages = true }
            }
            .onChange(of: composerFocused) { _, focused in
                if focused && atLatest { withAnimation { proxy.scrollTo("thread.bottom", anchor: .bottom) } }
            }
            .overlay(alignment: .bottomTrailing) {
                if hasNewMessages {
                    Button("新消息", systemImage: "arrow.down") {
                        atLatest = true; hasNewMessages = false
                        withAnimation { proxy.scrollTo("thread.bottom", anchor: .bottom) }
                    }.font(.subheadline.weight(.medium)).padding(12)
                        .background(p.card, in: Capsule()).padding(16)
                        .accessibilityIdentifier("thread.newMessages")
                }
            }
            .background(p.background).foregroundStyle(p.text)
            .navigationTitle(store.displayName(message.peer)).navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(p.background, for: .navigationBar, .tabBar)
            .toolbarBackground(.visible, for: .navigationBar, .tabBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                Text(lineCaption(store, gateway: message.gatewayId, line: message.actualLineId))
                    .font(.caption).foregroundStyle(p.subtle).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.vertical, 10).background(p.background)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .sheet(item: $expandedMessage) { message in MessageBodySheet(text: message.body) }
        }
    }
    private func messageBubble(_ item: SMSDTO) -> some View {
        VStack(alignment: item.direction == "outgoing" ? .trailing : .leading, spacing: 4) {
            HStack {
                if item.direction == "outgoing" { Spacer(minLength: 40) }
                Text(item.body).font(.body).foregroundStyle(p.text).padding(16)
                    .background(item.direction == "outgoing" ? p.tint.opacity(0.16) : p.card, in: RoundedRectangle(cornerRadius: 16))
                    .contextMenu {
                        Button("复制", systemImage: "doc.on.doc") { UIPasteboard.general.string = item.body }
                        Button("查看全文", systemImage: "arrow.up.left.and.arrow.down.right") { expandedMessage = item }
                    }
                if item.direction == "incoming" { Spacer(minLength: 40) }
            }
            Text(Date(timeIntervalSince1970: item.occurredAt / 1000), format: .dateTime.hour().minute())
                .font(.caption2).foregroundStyle(p.subtle).padding(.horizontal, 6)
        }
    }
    private var composer: some View {
        HStack(alignment: .bottom, spacing: 12) {
            TextField("短信", text: $text, axis: .vertical).lineLimit(1...5).focused($composerFocused).padding(12).background(p.input, in: RoundedRectangle(cornerRadius: 20))
            Button {
                guard let route = store.smsLines.first(where: { $0.gateway.id == message.gatewayId && $0.line.id == message.actualLineId }) else {
                    store.errorMessage = "原短信线路已不可用，请在新短信页面选择线路"; return
                }
                guard let draft = store.prepareSMS(peer: message.peer, text: text, route: route) else { return }
                Task { if await store.sendSMS(draft), text == draft.text { text = "" } }
            } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 32)).frame(minWidth: 44, minHeight: 44) }
            .disabled(text.isEmpty || store.busy).accessibilityLabel("发送短信")
        }.padding(.horizontal, 16).padding(.vertical, 12).background(p.background).overlay(alignment: .top) { Rectangle().fill(p.separator).frame(height: 0.5) }
    }
}
struct MessageBodySheet: View {
    let text: String
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            CloudPage(title: "短信全文") {
                Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("sms.fullBody")
            }.navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge: .bottom) {
                    Button("完成") { dismiss() }.buttonStyle(PrimaryCloudButton())
                        .padding(.horizontal, 20).padding(.vertical, 12).background(p.background)
                }
        }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
}
struct ComposeSMSView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @State private var peer = ""
    @State private var text = ""
    @State private var confirm = false
    @State private var pendingDraft: SMSDraft?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        CloudPage(title: "新短信") {
            TextField("收件人号码", text: $peer).accessibilityIdentifier("sms.recipient").keyboardType(.phonePad).padding(16).background(p.input, in: RoundedRectangle(cornerRadius: 12))
            NavigationLink { LinePickerView(choices: store.smsLines, selection: $store.selectedSMSLine) } label: { SelectedLineView(selection: store.selectedSMSLine) }.buttonStyle(.plain)
            TextEditor(text: $text).scrollContentBackground(.hidden).frame(minHeight: 200).padding(12).background(p.input, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel("短信内容").accessibilityIdentifier("sms.body")
            Text("\(text.count) 字 · 系统接受发送后，不代表对方已经收到").font(.caption).foregroundStyle(p.subtle)
        }.navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("发送") {
                        guard let route = store.selectedSMSLine else { return }
                        pendingDraft = store.prepareSMS(peer: peer, text: text, route: route)
                        confirm = pendingDraft != nil
                    }.accessibilityIdentifier("sms.submit")
                        .disabled(peer.isEmpty || text.isEmpty || store.selectedSMSLine?.gateway.online != true || store.busy)
                }
            }
            .alert("确认发送短信", isPresented: $confirm, presenting: pendingDraft) { draft in
                Button("确认发送") { Task { if await store.sendSMS(draft) { dismiss() } } }
                Button("取消", role: .cancel) {}
            } message: { draft in Text("使用 \(draft.routeLabel) 发送至 \(draft.peer)，运营商可能收取短信费用") }
            .onDisappear { pendingDraft = nil }
    }
}
