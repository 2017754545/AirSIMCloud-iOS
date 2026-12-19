import SwiftUI

struct MessagesView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @State private var query = ""
    @State private var deletingThreads: [SMSDTO] = []
    @State private var confirmDelete = false
    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var filtered: [SMSDTO] { store.searchMessages(searchTerm) }
    var body: some View {
        List {
            if filtered.isEmpty {
                EmptyCloudView(title: searchTerm.isEmpty ? "还没有短信" : "没有匹配的短信",
                    message: searchTerm.isEmpty ? "收到的新短信会通过云端推送提醒" : "试试其他姓名、号码或关键词", symbol: "message")
                    .listRowSeparator(.hidden).listRowBackground(Color.clear)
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
                                .font(.subheadline).lineLimit(2).accessibilityLabel(message.body)
                        }
                    }.padding(.vertical, 6)
                }.listRowBackground(Color.clear).listRowSeparator(.hidden, edges: .top)
                    .accessibilityValue(lineCaption(store, gateway: message.gatewayId, line: message.actualLineId))
                    .contextMenu {
                        Button("删除会话", systemImage:"trash", role:.destructive) { deletingThreads=[message];confirmDelete=true }
                            .disabled(store.deletingHistory)
                    }.deleteDisabled(store.deletingHistory)
            }.onDelete { indices in
                deletingThreads=indices.compactMap { filtered.indices.contains($0) ? filtered[$0] : nil };confirmDelete=true
            }
        }.listStyle(.plain).scrollContentBackground(.hidden).background { ClearGlassBackdrop() }
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationTitle("信息").navigationBarTitleDisplayMode(.inline).accessibilityIdentifier("messages.title")
            .modifier(MessageSearchToolbar(store: store, query: $query))
            .refreshable { await store.refresh() }
            .confirmationDialog("删除所选短信会话？",isPresented:$confirmDelete,titleVisibility:.visible) {
                Button("删除会话",role:.destructive) { let selected=deletingThreads;Task { await store.deleteHistory(threads:selected) } }
                Button("取消",role:.cancel) { deletingThreads=[] }
            } message: { Text("这些会话将从 Voxora 中删除，网关上的原始短信不受影响。") }
            .navigationDestination(item: $store.openedMessage) { message in
                MessageThreadView(store: store, message: message, initialMessageID: message.id).id(message.id)
            }
    }
    private func routeTag(_ message: SMSDTO) -> String {
        guard let gateway = store.gateways.first(where: { $0.id == message.gatewayId }),
              let line = gateway.lines.first(where: { $0.id == message.actualLineId }) else { return "原线路" }
        return line.displayLabel.isEmpty ? "SIM \(line.slotIndex + 1)" : line.displayLabel
    }
}
private struct MessageSearchToolbar: ViewModifier {
    let store: CloudStore
    @Binding var query: String
    private var compose: some View {
        NavigationLink { ComposeSMSView(store: store) } label: { Image(systemName: "square.and.pencil") }
            .accessibilityLabel("新短信")
    }
    func body(content: Content) -> some View {
        content.searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索姓名、号码或内容")
            .toolbar {
                ToolbarItem(placement:.topBarLeading) { EditButton().accessibilityIdentifier("history.messages.edit") }
                ToolbarItem(placement: .topBarTrailing) { compose }
            }
    }

}
private struct ConversationScrollMetrics: Equatable {
    let contentHeight: CGFloat
    let visibleBottom: CGFloat
}
struct MessageThreadView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss
    @State private var deletingMessage: SMSDTO?
    let message: SMSDTO
    let initialMessageID: String?
    @State private var positionedMessageID: String?
    init(store: CloudStore, message: SMSDTO, initialMessageID: String? = nil) {
        self.store = store; self.message = message; self.initialMessageID = initialMessageID
        _positionedMessageID = State(initialValue: initialMessageID)
        _atLatest = State(initialValue: initialMessageID == nil)
    }
    @State private var text = ""
    @State private var expandedMessage: SMSDTO?
    @State private var showingContact = false
    @State private var atLatest: Bool
    @State private var hasNewMessages = false
    @State private var scrollingToLatest = false
    private var navigationOverlap: CGFloat { if #available(iOS 26.0, *) { 54 } else { 44 } }
    @FocusState private var composerFocused: Bool
    private var threadMessages: [SMSDTO] {
        let values = store.messages.filter { $0.threadId == message.threadId }
        return values.sorted { $0.occurredAt < $1.occurredAt }
    }
    var body: some View {
        ScrollViewReader { _ in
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
                }.scrollTargetLayout()
                    .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollPosition(id: $positionedMessageID, anchor: initialMessageID == nil ? .bottom : .center)
            .defaultScrollAnchor(initialMessageID == nil ? .bottom : .top, for: .initialOffset)
            .defaultScrollAnchor(atLatest ? .bottom : nil, for: .sizeChanges)
            .onScrollGeometryChange(for: ConversationScrollMetrics.self) { geometry in
                ConversationScrollMetrics(contentHeight: geometry.contentSize.height, visibleBottom: geometry.visibleRect.maxY)
            } action: { previous, current in
                // Content growth must retain the reading position observed before the new message.
                if current.visibleBottom >= current.contentHeight - 60 {
                    atLatest = true; hasNewMessages = false; scrollingToLatest = false
                } else if !scrollingToLatest && previous.contentHeight == current.contentHeight {
                    atLatest = current.visibleBottom >= current.contentHeight - 60
                }
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { scrollingToLatest = false }
            }
            .onChange(of: threadMessages.last?.id) { _, latest in
                guard let latest else { return }
                if atLatest {
                    scrollingToLatest = true
                    withAnimation { positionedMessageID = latest }
                }
                else { hasNewMessages = true }
            }
            .onChange(of: threadMessages.isEmpty) { _, empty in if empty { dismiss() } }
            .onChange(of: composerFocused) { _, focused in
                if focused && atLatest, let latest = threadMessages.last?.id {
                    scrollingToLatest = true
                    withAnimation { positionedMessageID = latest }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if hasNewMessages {
                    Button("新消息", systemImage: "arrow.down") {
                        guard let latest = threadMessages.last?.id else { return }
                        atLatest = true; hasNewMessages = false; scrollingToLatest = true
                        withAnimation { positionedMessageID = latest }
                    }.font(.subheadline.weight(.medium)).padding(12)
                        .background(p.card, in: Capsule()).padding(16)
                        .accessibilityIdentifier("thread.newMessages")
                }
            }
            .background { ClearGlassBackdrop() }.foregroundStyle(p.text)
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
                    }.buttonStyle(.plain).frame(maxWidth: 260)
                        .accessibilityLabel("联系人详情").accessibilityIdentifier("thread.contact")
                    PhoneLocationLabel(number: message.peer)
                }.padding(.top, -navigationOverlap).padding(.bottom, 10).frame(maxWidth: .infinity)
            }
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .toolbar(.hidden, for: .bottomBar)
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
            .confirmationDialog("删除这条短信？",isPresented:Binding(get:{deletingMessage != nil},set:{if !$0 {deletingMessage=nil}}),titleVisibility:.visible) {
                Button("删除短信",role:.destructive) {
                    guard let selected=deletingMessage else {return};deletingMessage=nil
                    Task { await store.deleteHistory(messages:[selected]) }
                }
                Button("取消",role:.cancel) { deletingMessage=nil }
            } message: { Text("将从 Voxora 中删除这条短信，网关上的原始短信不受影响。") }
        }
    }
    private func messageBubble(_ item: SMSDTO) -> some View {
        let outgoing = item.direction == "outgoing"
        return HStack {
            if outgoing { Spacer(minLength: 56) }
            SMSContentText(text: item.body).font(.body).foregroundStyle(outgoing ? p.onTint : p.text)
                .tint(outgoing ? p.onTint : p.tint)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(outgoing ? p.tint : p.input, in: SMSBubbleShape(outgoing: outgoing))
                .contextMenu {
                    ForEach(SMSContent(text: item.body).codes, id: \.self) { code in
                        Button("拷贝验证码 \(code)", systemImage: "doc.on.doc") { UIPasteboard.general.string = code }
                    }
                    Button("复制", systemImage: "doc.on.doc") { UIPasteboard.general.string = item.body }
                    Button("查看全文", systemImage: "arrow.up.left.and.arrow.down.right") { expandedMessage = item }
                    Button("删除短信",systemImage:"trash",role:.destructive) { deletingMessage=item }.disabled(store.deletingHistory)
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
        let width = rect.width, height = rect.height, radius = min(20, min(rect.height / 2, max(0, (rect.width - 8) / 2)))
        // One continuous contour avoids overlapping subpaths cutting a white notch into the bubble.
        var path = Path()
        path.move(to: CGPoint(x: 4 + radius, y: 0))
        path.addLine(to: CGPoint(x: width - 4 - radius, y: 0))
        path.addQuadCurve(to: CGPoint(x: width - 4, y: radius), control: CGPoint(x: width - 4, y: 0))
        path.addLine(to: CGPoint(x: width - 4, y: height - radius))
        path.addQuadCurve(to: CGPoint(x: width - 4 - radius, y: height), control: CGPoint(x: width - 4, y: height))
        path.addLine(to: CGPoint(x: min(24, width / 2), y: height))
        path.addQuadCurve(to: CGPoint(x: 0, y: height), control: CGPoint(x: 12, y: height))
        path.addQuadCurve(to: CGPoint(x: 6, y: height - 15), control: CGPoint(x: 8, y: height - 2))
        path.addLine(to: CGPoint(x: 4, y: height - radius))
        path.addLine(to: CGPoint(x: 4, y: radius))
        path.addQuadCurve(to: CGPoint(x: 4 + radius, y: 0), control: CGPoint(x: 4, y: 0))
        path.closeSubpath()
        return outgoing ? path.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: width, ty: 0)) : path
    }
}
struct MessageBodySheet: View {
    let text: String
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            CloudPage(title: "短信全文") {
                SMSContentText(text: text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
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
    private enum Field: Hashable { case peer, body }
    @FocusState private var editing: Field?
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
                        .focused($editing, equals: .peer)
                }
                NavigationLink { LinePickerView(choices: store.smsLines, selection: $store.selectedSMSLine, purpose: .sms) } label: {
                    LabeledContent("发送号码", value: store.selectedSMSLine?.line.caption ?? "选择号码")
                }
            }
            Section {
                TextEditor(text: $text).scrollContentBackground(.hidden).frame(minHeight: 200)
                    .focused($editing, equals: .body)
                    .accessibilityLabel("短信内容").accessibilityIdentifier("sms.body")
            } footer: { Text("\(text.count) 字 · 系统接受发送后，不代表对方已经收到") }
        }.navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if editing != nil { HStack { Spacer(); Button("完成") { editing = nil } }.padding(.horizontal, 20).frame(minHeight: 44).background(.bar) }
            }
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
