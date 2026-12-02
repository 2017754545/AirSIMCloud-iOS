import SwiftUI

struct MessagesView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @State private var query = ""
    private var filtered: [SMSDTO] {
        store.latestMessages.filter {
            query.isEmpty || $0.peer.contains(query) || $0.body.contains(query) || store.displayName($0.peer).contains(query)
        }
    }
    var body: some View {
        CloudPage(title: "") {
            HStack {
                CloudPageHeading(title: "短信", subtitle: "来自你的 SIM 号码").accessibilityIdentifier("messages.title")
                Spacer()
                NavigationLink { ComposeSMSView(store: store) } label: { Image(systemName: "square.and.pencil").font(.system(size: 22)).frame(width: 44, height: 44).accessibilityLabel("新短信") }
            }
            CloudSearchField(title: "搜索姓名、号码或内容", text: $query)
            if filtered.isEmpty {
                if query.isEmpty {
                    EmptyCloudView(title: "还没有短信", message: "收到的新短信会通过云端推送提醒", symbol: "bubble.left.and.bubble.right")
                    NavigationLink("写新短信") { ComposeSMSView(store: store) }.buttonStyle(PrimaryCloudButton())
                } else {
                    EmptyCloudView(title: "没有匹配的短信", message: "试试其他姓名、号码或关键词", symbol: "magnifyingglass")
                }
            } else {
                CloudCard {
                    ForEach(filtered) { message in
                        NavigationLink { MessageThreadView(store: store, message: message) } label: {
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
struct MessageThreadView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    let message: SMSDTO
    @State private var text = ""
    @State private var expandedMessage: SMSDTO?
    var body: some View {
        CloudPage(title: store.displayName(message.peer)) {
            Text(lineCaption(store, gateway: message.gatewayId, line: message.actualLineId)).font(.caption).foregroundStyle(p.subtle)
            ForEach(store.messages.filter { $0.threadId == message.threadId }.sorted { $0.occurredAt < $1.occurredAt }) { item in
                HStack {
                    if item.direction == "outgoing" { Spacer(minLength: 40) }
                    Button { expandedMessage = item } label: {
                        Text(item.body).font(.system(size: 16)).foregroundStyle(p.text).padding(16)
                            .background(item.direction == "outgoing" ? p.tint.opacity(0.16) : p.card, in: RoundedRectangle(cornerRadius: 16))
                    }.buttonStyle(.plain)
                    if item.direction == "incoming" { Spacer(minLength: 40) }
                }
                Text(Date(timeIntervalSince1970: item.occurredAt / 1000).formatted()).font(.caption2).foregroundStyle(p.subtle).frame(maxWidth: .infinity)
            }
        }.navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                HStack(alignment: .bottom, spacing: 12) {
                    TextField("短信", text: $text, axis: .vertical).lineLimit(1...5).padding(12).background(p.input, in: RoundedRectangle(cornerRadius: 20))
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
            .sheet(item: $expandedMessage) { message in MessageBodySheet(text: message.body) }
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
