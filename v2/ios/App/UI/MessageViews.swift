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
                        NativeContactAvatar(size: 46).padding(.top, 4)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(store.displayName(message.peer)).font(.body.weight(.semibold)).foregroundStyle(p.text)
                                Spacer(minLength: 4)
                                Text(Date(timeIntervalSince1970: message.occurredAt / 1000), format: .dateTime.month().day())
                                    .font(.caption).foregroundStyle(p.subtle)
                            }
                            (Text(routeTag(message)).font(.caption2).foregroundColor(p.subtle) +
                             Text("  " + message.body).foregroundColor(p.subtle))
                                .font(.subheadline).lineLimit(2)
                        }
                    }.padding(.vertical, 6)
                }.listRowBackground(p.card)
            }
        }.listStyle(.plain).scrollContentBackground(.hidden).background(p.card)
            .navigationTitle("信息").accessibilityIdentifier("messages.title")
            .searchable(text: $query, prompt: "搜索姓名、号码或内容")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { ComposeSMSView(store: store) } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("新短信")
                }
            }.refreshable { await store.refresh() }
    }
    private func routeTag(_ message: SMSDTO) -> String {
        guard let gateway = store.gateways.first(where: { $0.id == message.gatewayId }),
              let line = gateway.lines.first(where: { $0.id == message.actualLineId }) else { return "原线路" }
        return line.displayLabel.isEmpty ? "SIM \(line.slotIndex + 1)" : line.displayLabel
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
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 6) {
                    Button { showingContact = true } label: {
                        VStack(spacing: 0) {
                            NativeContactAvatar(size: 60)
                            HStack(spacing: 5) {
                                Text(store.displayName(message.peer)).font(.headline).lineLimit(1)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(p.subtle)
                            }.foregroundStyle(p.text).padding(.horizontal, 14).padding(.vertical, 6).nativeMessageSurface()
                        }
                    }.buttonStyle(.plain).accessibilityLabel("联系人详情").accessibilityIdentifier("thread.contact")
                    PhoneLocationLabel(number: message.peer)
                }.padding(.bottom, 10).frame(maxWidth: .infinity).background(.bar)
            }
            .toolbar(.visible, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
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
                .background(outgoing ? Color(uiColor: .systemGreen) : p.input, in: SMSBubbleShape(outgoing: outgoing))
                .contextMenu {
                    Button("复制", systemImage: "doc.on.doc") { UIPasteboard.general.string = item.body }
                    Button("查看全文", systemImage: "arrow.up.left.and.arrow.down.right") { expandedMessage = item }
                }
            if !outgoing { Spacer(minLength: 56) }
        }
    }
    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            Menu {
                Button("联系人详情", systemImage: "person.crop.circle") { showingContact = true }
                Button("复制号码", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.peer }
                NavigationLink("设备与 SIM 信息") { GatewayDetailView(store: store, gatewayID: message.gatewayId) }
            } label: { Image(systemName: "plus").font(.system(size: 24)).frame(width: 44, height: 44).nativeCallSurface() }
                .accessibilityLabel("对话选项")
            HStack(alignment: .bottom, spacing: 4) {
            TextField("信息 · 短信", text: $text, axis: .vertical).lineLimit(1...5).focused($composerFocused)
                .accessibilityIdentifier("thread.composer").padding(.leading, 16).padding(.vertical, 12)
            Button {
                guard let route = store.smsLines.first(where: { $0.gateway.id == message.gatewayId && $0.line.id == message.actualLineId }) else {
                    store.errorMessage = "原短信线路已不可用，请在新短信页面选择线路"; return
                }
                guard let draft = store.prepareSMS(peer: message.peer, text: text, route: route) else { return }
                Task { if await store.sendSMS(draft), text == draft.text { text = "" } }
            } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 32)).frame(minWidth: 44, minHeight: 44) }
            .disabled(text.isEmpty || store.busy).accessibilityLabel("发送短信")
            }.padding(.trailing, 4).nativeMessageSurface()
        }.padding(.horizontal, 16).padding(.vertical, 8).nativeCallGroup()
    }
}

private struct SMSBubbleShape: Shape {
    let outgoing: Bool
    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: rect.insetBy(dx: 4, dy: 0), cornerRadius: 20)
        let x = outgoing ? rect.maxX : rect.minX
        let direction: CGFloat = outgoing ? -1 : 1
        path.move(to: CGPoint(x: x + direction * 10, y: rect.maxY - 18))
        path.addQuadCurve(to: CGPoint(x: x, y: rect.maxY), control: CGPoint(x: x + direction * 5, y: rect.maxY - 3))
        path.addQuadCurve(to: CGPoint(x: x + direction * 22, y: rect.maxY - 7), control: CGPoint(x: x + direction * 10, y: rect.maxY))
        path.closeSubpath()
        return path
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
