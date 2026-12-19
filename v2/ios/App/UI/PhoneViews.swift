import SwiftUI

struct HomeView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @State private var query = ""
    @State private var filter = "全部"
    private var filtered: [CallDTO] {
        store.calls.filter {
            (query.isEmpty || $0.peer.contains(query) || store.displayName($0.peer).localizedCaseInsensitiveContains(query)) &&
            (filter == "全部" || $0.terminalReason == "missed")
        }.sorted { $0.startedAt > $1.startedAt }
    }
    var body: some View {
        List {
            if filtered.isEmpty {
                EmptyCloudView(title: store.calls.isEmpty ? "还没有通话记录" : "没有匹配的通话", message: "使用拨号键盘开始通话", symbol: "phone")
                    .listRowSeparator(.hidden).listRowBackground(Color.clear)
                Button("去拨号") { store.tab = 1 }.listRowBackground(Color.clear)
            }
            ForEach(filtered) { call in
                NavigationLink { CallDetailView(store: store, call: call) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: call.terminalReason == "missed" ? "phone.arrow.down.left" : "phone")
                            .foregroundStyle(p.subtle).frame(width: 24)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(store.displayName(call.peer)).font(.body.weight(.semibold))
                                .foregroundStyle(call.terminalReason == "missed" ? p.negative : p.text)
                            Text(lineCaption(store, gateway: call.gatewayId, line: call.actualLineId))
                                .font(.caption).foregroundStyle(p.subtle).lineLimit(1)
                            PhoneLocationLabel(number: call.peer)
                        }
                        Spacer(minLength: 4)
                        Text(Date(timeIntervalSince1970: call.startedAt / 1000), format: .dateTime.month().day())
                            .font(.subheadline).foregroundStyle(p.subtle)
                    }.padding(.vertical, 4)
                }.modifier(CallHistoryDeleteActions(store: store, call: call))
                    .deleteDisabled(call.state != "ended" || store.deletingHistory)
            }.onDelete { indices in
                let selected=indices.compactMap { filtered.indices.contains($0) ? filtered[$0] : nil }
                Task { await store.deleteHistory(calls:selected) }
            }.listRowBackground(Color.clear)
        }.listStyle(.plain).scrollContentBackground(.hidden).background { ClearGlassBackdrop() }
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationTitle("通话").accessibilityIdentifier("home.title")
            .searchable(text: $query, prompt: "搜索联系人或号码")
            .refreshable { await store.refresh() }
            .navigationDestination(item: $store.openedCall) { call in
                CallDetailView(store: store, call: call).id(call.id)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton().accessibilityIdentifier("history.calls.edit") }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("通话筛选", selection: $filter) {
                            Text("全部").tag("全部"); Text("未接来电").tag("未接来电")
                        }
                    } label: { Image(systemName: "line.3.horizontal.decrease") }.accessibilityLabel("通话筛选")
                }
            }
    }
}
@MainActor func lineCaption(_ store: CloudStore, gateway: String, line: String) -> String {
    guard let g = store.gateways.first(where: { $0.id == gateway }), let l = g.lines.first(where: { $0.id == line }) else { return "原线路暂不可用" }
    return "\(g.name) · SIM \(l.slotIndex + 1) · \(l.caption)"
}
enum LinePurpose { case call, sms }
struct LinePickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    let choices: [LineSelection]
    @Binding var selection: LineSelection?
    var purpose: LinePurpose = .call
    var onSelect: ((LineSelection) -> Void)? = nil
    var body: some View {
        List {
            Section {
                if choices.isEmpty {
                    ContentUnavailableView("没有可用线路", systemImage: "simcard", description: Text(purpose == .sms ? "请检查网关的 SIM 卡与短信权限" : "请检查网关的 SIM 卡与通话权限"))
                }
                ForEach(choices) { route in
                    Button {
                        selection = route; dismiss(); onSelect?(route)
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("\(route.gateway.name) · SIM \(route.line.slotIndex + 1)").foregroundStyle(p.text)
                                Text(route.line.numberText).font(.subheadline).foregroundStyle(p.subtle)
                                Text(route.gateway.online ? route.line.carrierName : "离线")
                                    .font(.caption).foregroundStyle(p.subtle)
                            }
                            Spacer()
                            if selection?.id == route.id { Image(systemName: "checkmark").foregroundStyle(p.tint) }
                        }.padding(.vertical, 4)
                    }.disabled(!route.gateway.online).accessibilityIdentifier("line.\(route.id)")
                }
            } header: { Text("选择现在要使用的号码") }
              footer: { Text(purpose == .sms ? "仅通过所选设备与 SIM 卡发送短信" : "仅通过所选设备与 SIM 卡拨打") }
                .listRowBackground(p.card.opacity(0.82))
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background { ClearGlassBackdrop() }
            .navigationTitle("设备与号码选择").navigationBarTitleDisplayMode(.inline)
    }
}
struct SelectedLineView: View {
    @Environment(\.palette) private var p
    let selection: LineSelection?
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "iphone").font(.system(size: 20)).foregroundStyle(p.tint).frame(width: 34, height: 34).background(p.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(selection?.gateway.name ?? "选择设备与号码").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if let selection {
                        Text(selection.gateway.online ? "在线" : "离线").font(.caption2.weight(.medium)).foregroundStyle(selection.gateway.online ? p.positive : p.subtle)
                            .padding(.horizontal, 6).padding(.vertical, 2).background((selection.gateway.online ? p.positive : p.subtle).opacity(0.12), in: Capsule())
                    }
                }
                if let route = selection {
                    Text("\(route.line.caption) · SIM \(route.line.slotIndex + 1)").font(.caption).foregroundStyle(p.subtle).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.system(size: 13)).foregroundStyle(p.subtle)
        }.foregroundStyle(p.text).padding(.horizontal, 12).padding(.vertical, 12)
            .background(p.card, in: RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(p.separator, lineWidth: 0.5))
    }
}
struct DialView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @State private var choosing = false
    @State private var requestedNumber: String?
    @State private var selectedDial: (number: String, route: LineSelection)?
    var body: some View {
        GeometryReader { geometry in
            let keySize = min(88.0, max(64.0, geometry.size.width / 5.0))
            ScrollView {
                VStack(spacing: 24) {
                    Menu {
                        Picker("选择现在要使用的号码", selection: Binding<String?>(
                            get: { store.selectedCallLine?.id },
                            set: { id in store.chooseCallLine(store.callLines.first { $0.id == id }) })) {
                            Text("每次拨号时询问").tag(nil as String?)
                            ForEach(store.callLines) { route in
                                Text(routeLabel(route)).tag(route.id as String?).disabled(!route.gateway.online)
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(store.selectedCallLine.map { "\($0.gateway.name)-SIM\($0.line.slotIndex + 1)" } ?? "选择号码")
                                .font(.title3.weight(.medium)).lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                        }.frame(minHeight: 44)
                    }.accessibilityIdentifier("dial.line").accessibilityValue(store.selectedCallLine.map(routeLabel) ?? "每次拨号时询问")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 0)
                    VStack(spacing: 6) {
                        Text(store.dialedNumber.isEmpty ? " " : store.dialedNumber)
                            .font(.system(size: 30, weight: .regular)).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.4).frame(minHeight: 44).accessibilityIdentifier("dial.number")
                        let name = store.displayName(store.dialedNumber)
                        Text(name == store.dialedNumber ? " " : name).font(.subheadline).foregroundStyle(p.tint)
                        PhoneLocationLabel(number: store.dialedNumber)
                    }.frame(maxWidth: .infinity)
                    PhoneKeypad(keySize: keySize, keyTint: p.tint.opacity(0.05)) { value in if store.dialedNumber.count < 32 { store.dialedNumber += value } }
                    HStack(spacing: 24) {
                        Color.clear.frame(width: keySize, height: keySize)
                        Button(action: placeCall) {
                            Image(systemName: "phone.fill").font(.system(size: 30)).foregroundStyle(.white)
                                .frame(width: keySize, height: keySize).nativeCallSurface(tint: Color(hex: 0x16868c))
                        }.disabled(store.busy || store.pendingDial != nil || store.dialedNumber.isEmpty)
                            .accessibilityLabel("拨打电话").accessibilityIdentifier("dial.call")
                        Button {
                            if !store.dialedNumber.isEmpty { store.dialedNumber.removeLast() }
                        } label: {
                            Image(systemName: "delete.left.fill").font(.system(size: 24)).foregroundStyle(p.secondary)
                                .frame(width: keySize, height: keySize)
                        }.accessibilityLabel("删除最后一位")
                    }.frame(maxWidth: .infinity)
                    Spacer(minLength: 0)
                }.padding(.horizontal, 28).padding(.vertical, 12)
                    .frame(maxWidth: 440).frame(minHeight: geometry.size.height).frame(maxWidth: .infinity)
            }.scrollBounceBehavior(.basedOnSize)
        }.background { ClearGlassBackdrop() }.toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $choosing, onDismiss: {
                requestedNumber = nil
                if let selectedDial {
                    self.selectedDial = nil
                    Task { await store.dial(peer: selectedDial.number, route: selectedDial.route) }
                }
            }) {
                NavigationStack {
                    LinePickerView(choices: store.callLines, selection: $store.selectedCallLine) { selected in
                        guard let number = requestedNumber else { return }
                        selectedDial = (number, selected)
                    }.toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { choosing = false } } }
                }.presentationDetents([.medium, .large])
            }
    }
    private func routeLabel(_ route: LineSelection) -> String {
        "\(route.gateway.name) · SIM \(route.line.slotIndex + 1) · \(route.line.numberText)\(route.gateway.online ? "" : "（离线）")"
    }
    private func placeCall() {
        guard !store.dialedNumber.isEmpty else { return }
        if let route = store.selectedCallLine,
           store.callLines.contains(where: { $0.id == route.id && $0.gateway.online }) {
            Task { await store.dial(route: route) }
        } else {
            requestedNumber = store.dialedNumber; choosing = true
        }
    }
}
struct PhoneKeypad: View {
    @Environment(\.palette) private var p
    var allowsPlus = true
    var keySize: CGFloat = 76
    var keyTint: Color? = nil
    var onKey: (String) -> Void
    private let labels = ["", "ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ", "", "+", ""]
    private let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "0", "#"]
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(keySize), spacing: 24), count: 3), spacing: 20) {
            ForEach(Array(keys.enumerated()), id: \.offset) { index, key in
                VStack(spacing: 2) {
                        Text(key).font(.system(size: 30, weight: .regular))
                        Text(labels[index]).font(.system(size: 10, weight: .semibold)).tracking(2).frame(height: 12).foregroundStyle(p.text)
                    }.foregroundStyle(p.text).frame(width: keySize, height: keySize).nativeCallSurface(tint: keyTint)

                    .contentShape(Circle())
                    .gesture(LongPressGesture(minimumDuration: 0.5).exclusively(before: TapGesture()).onEnded { result in
                        switch result {
                        case .first: onKey(key == "0" && allowsPlus ? "+" : key)
                        case .second: onKey(key)
                        }
                    })
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton).accessibilityLabel(key).accessibilityIdentifier("key.\(key)")
                    .accessibilityAction { onKey(key) }
            }
        }.frame(maxWidth: .infinity).nativeCallGroup()
    }
}
struct CallDetailView: View {
    @Bindable var store: CloudStore
    @Environment(\.dismiss) private var dismiss
    @State private var contactActions = NativeContactActions()
    @State private var detailTab = 0
    @State private var headerVisible = true
    let call: CallDTO
    @State private var choosing = false
    @State private var route: LineSelection?
    @State private var callbackSelection: LineSelection?
    @State private var composing = false
    @Environment(\.palette) private var p
    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    NativeContactHeader(name: store.displayName(call.peer), number: call.peer,
                        lineLabel: lineCaption(store, gateway: call.gatewayId, line: call.actualLineId))
                        .onScrollVisibilityChange(threshold: 0.2) { headerVisible = $0 }
                    HStack(spacing: 28) {
                        NativeContactAction(title: "信息", symbol: "message.fill") { composing = true }
                        NativeContactAction(title: "呼叫", symbol: "phone.fill", action: callback)
                    }.frame(maxWidth: .infinity).nativeCallGroup()
                }.padding(.bottom, 4)
            }.listRowBackground(Color.clear).listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0))
            Section {
                Picker("联系人内容", selection: $detailTab) { Text("详细信息").tag(0); Text("语音留言").tag(1) }.pickerStyle(.segmented)
            }.listRowBackground(Color.clear).listRowSeparator(.hidden)
            if detailTab == 1 {
                Section { VoicemailContactRows(store: store, numbers: [call.peer]) }
            } else {
            Section {
                NativePhoneNumberRow(number: call.peer, action: callback)
            }.listRowBackground(p.card)
            Section {
                NativeCallHistoryRow(call: call).accessibilityIdentifier("call.detail.summary")
                NavigationLink {
                    ContactCallHistoryView(store: store, name: store.displayName(call.peer), numbers: [call.peer])
                } label: { Text("通话记录") }
                    .accessibilityIdentifier("call.detail.history")
            }.listRowBackground(p.card)
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("原通话线路").font(.subheadline)
                    Text(lineCaption(store, gateway: call.gatewayId, line: call.actualLineId))
                        .font(.body).foregroundStyle(p.subtle).fixedSize(horizontal: false, vertical: true)
                }
            } footer: { Text("回拨使用原设备与 SIM；原线路不可用时需重新选择") }
                .listRowBackground(p.card)
            NativeContactManagementSection(actions: contactActions, name: store.displayName(call.peer), numbers: [call.peer],
                contactID: store.contacts.first { $0.numbers.contains { (PhoneLocationDirectory.mobile($0) ?? PhoneNumberText.dialable($0)) == (PhoneLocationDirectory.mobile(call.peer) ?? PhoneNumberText.dialable(call.peer)) } }?.id)
            if call.state == "ended" {
                Section {
                    Button("删除通话记录",role:.destructive) { Task { if await store.deleteHistory(calls:[call]) { dismiss() } } }
                        .disabled(store.deletingHistory).accessibilityIdentifier("history.call.delete")
                }.listRowBackground(p.card.opacity(0.82))
            }
            }
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background(NativeContactBackdrop())
            .modifier(NativeContactPresentation(actions: contactActions, store: store))
            .navigationTitle(headerVisible ? "" : store.displayName(call.peer)).navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $composing) {
                NavigationStack {
                    ComposeSMSView(store: store, initialPeer: call.peer)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { composing = false } } }
                }
            }
            .sheet(isPresented: $choosing, onDismiss: {
                if let selected = callbackSelection {
                    callbackSelection = nil
                    Task { await store.dial(peer: call.peer, route: selected) }
                }
            }) {
                NavigationStack {
                    LinePickerView(choices: store.callLines.filter { $0.gateway.id == call.gatewayId }, selection: $route,
                        onSelect: { selected in callbackSelection = selected })
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { choosing = false } } }
                }
            }
    }
    private func callback() {
        if let original = store.callbackRoute(call) { Task { await store.dial(peer: call.peer, route: original) } }
        else { choosing = true }
    }
}
