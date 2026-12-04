import SwiftUI

struct MessagesView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @State private var query = ""
    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var filtered: [SMSDTO] { store.searchMessages(searchTerm) }
    var body: some View {
        List {
            if filtered.isEmpty {
                EmptyCloudView(title: searchTerm.isEmpty ? "还没有短信" : "没有匹配的短信",
                    message: searchTerm.isEmpty ? "收到的新短信会通过云端推送提醒" : "试试其他姓名、号码或关键词", symbol: "message")
                    .listRowSeparator(.hidden)
            }
            ForEach(filtered) { message in
                NavigationLink { MessageThreadView(store: store, message: message, initialMessageID: searchTerm.isEmpty ? nil : message.id) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        CloudAvatar(name: store.displayName(message.peer))
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(store.displayName(message.peer)).font(.body.weight(.semibold)).foregroundStyle(p.text)
                                Spacer(minLength: 4)
                                Text(Date(timeIntervalSince1970: message.occurredAt / 1000), format: .dateTime.month().day())
                                    .font(.caption).foregroundStyle(p.subtle)
                            }
                            Text(message.body).font(.subheadline).foregroundStyle(p.secondary).lineLimit(2)
                            PhoneLocationLabel(number: message.peer)
                            Text(lineCaption(store, gateway: message.gatewayId, line: message.actualLineId))
                                .font(.caption2).foregroundStyle(p.subtle).lineLimit(1)
                        }
                    }.padding(.vertical, 6)
                }.listRowBackground(p.card)
            }
        }.listStyle(.plain).scrollContentBackground(.hidden).background(p.card)
            .navigationTitle("短信").accessibilityIdentifier("messages.title")
            .searchable(text: $query, prompt: "搜索姓名、号码或内容")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { ComposeSMSView(store: store) } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("新短信")
                }
            }.refreshable { await store.refresh() }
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
    @State private var showingContact = false
    @State private var atLatest = true
    @State private var hasNewMessages = false
    @FocusState private var composerFocused: Bool
    private var threadMessages: [SMSDTO] {
        store.messages.filter { $0.threadId == message.threadId }.sorted { $0.occurredAt < $1.occurredAt }
    }
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(Array(threadMessages.enumerated()), id: \.element.id) { index, item in
                        if index == 0 || item.occurredAt - threadMessages[index - 1].occurredAt > 300000 {
                            Text(Date(timeIntervalSince1970: item.occurredAt / 1000), format: .dateTime.month().day().hour().minute())
                                .font(.caption).foregroundStyle(p.subtle).padding(.vertical, 8)
                        }
                        messageBubble(item).id(item.id)
                    }
                    Color.clear.frame(height: 1).id("thread.bottom")
                }.padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: 640).frame(maxWidth: .infinity)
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
            .background(p.card).foregroundStyle(p.text)
            .navigationTitle(store.displayName(message.peer)).navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top, spacing: 0) {
                if PhoneLocationDirectory.shared?.lookup(message.peer) != nil {
                    PhoneLocationLabel(number: message.peer).padding(.vertical, 4)
                        .frame(maxWidth: .infinity).background(p.background)
                }
            }
            .toolbar(.visible, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Button { showingContact = true } label: {
                        VStack(spacing: 2) {
                            CloudAvatar(name: store.displayName(message.peer), size: 32)
                            HStack(spacing: 3) {
                                Text(store.displayName(message.peer)).font(.caption.weight(.semibold)).lineLimit(1)
                                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
                            }.foregroundStyle(.primary)
                        }
                    }.accessibilityLabel("联系人详情").accessibilityIdentifier("thread.contact")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Text(lineCaption(store, gateway: message.gatewayId, line: message.actualLineId))
                        NavigationLink("设备与 SIM 信息") { GatewayDetailView(store: store, gatewayID: message.gatewayId) }
                    } label: { Image(systemName: "simcard") }.accessibilityLabel("短信线路")
                }
            }
            .sheet(isPresented: $showingContact) {
                NavigationStack {
                    ContactDetailView(store: store, contact: LocalContact(id: message.threadId,
                        name: store.displayName(message.peer), numbers: [message.peer]))
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showingContact = false } } }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .sheet(item: $expandedMessage) { message in MessageBodySheet(text: message.body) }
        }
    }
    private func messageBubble(_ item: SMSDTO) -> some View {
        let outgoing = item.direction == "outgoing"
        return HStack {
            if outgoing { Spacer(minLength: 56) }
            Text(item.body).font(.body).foregroundStyle(outgoing ? .white : p.text)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(outgoing ? Color(uiColor: .systemGreen) : p.input,
                    in: UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: outgoing ? 20 : 5,
                        bottomTrailingRadius: outgoing ? 5 : 20, topTrailingRadius: 20))
                .contextMenu {
                    Button("复制", systemImage: "doc.on.doc") { UIPasteboard.general.string = item.body }
                    Button("查看全文", systemImage: "arrow.up.left.and.arrow.down.right") { expandedMessage = item }
                }
            if !outgoing { Spacer(minLength: 56) }
        }
    }
    private var composer: some View {
        HStack(alignment: .bottom, spacing: 12) {
            TextField("短信", text: $text, axis: .vertical).lineLimit(1...5).focused($composerFocused).padding(.horizontal, 14).padding(.vertical, 10)
                .background(p.card, in: RoundedRectangle(cornerRadius: 22))
                .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(p.separator, lineWidth: 1))
            Button {
                guard let route = store.smsLines.first(where: { $0.gateway.id == message.gatewayId && $0.line.id == message.actualLineId }) else {
                    store.errorMessage = "原短信线路已不可用，请在新短信页面选择线路"; return
                }
                guard let draft = store.prepareSMS(peer: message.peer, text: text, route: route) else { return }
                Task { if await store.sendSMS(draft), text == draft.text { text = "" } }
            } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 32)).frame(minWidth: 44, minHeight: 44) }
            .disabled(text.isEmpty || store.busy).accessibilityLabel("发送短信")
        }.padding(.horizontal, 16).padding(.vertical, 8).background(.bar)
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
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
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
    init(store: CloudStore, initialPeer: String = "") {
        self.store = store; _peer = State(initialValue: initialPeer)
    }
    var body: some View {
        NativeSettingsPage(title: "新短信") {
            Section {
                HStack {
                    Text("收件人").foregroundStyle(p.subtle)
                    TextField("收件人号码", text: $peer).accessibilityIdentifier("sms.recipient").keyboardType(.phonePad)
                }
                NavigationLink { LinePickerView(choices: store.smsLines, selection: $store.selectedSMSLine, purpose: .sms) } label: {
                    LabeledContent("发送号码", value: store.selectedSMSLine?.line.caption ?? "选择号码")
                }
            }
            Section {
                TextEditor(text: $text).scrollContentBackground(.hidden).frame(minHeight: 200)
                    .accessibilityLabel("短信内容").accessibilityIdentifier("sms.body")
            } footer: { Text("\(text.count) 字 · 系统接受发送后，不代表对方已经收到") }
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
