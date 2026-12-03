import SwiftUI

struct HomeView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @State private var query = ""
    @State private var filter = "全部"
    private var filtered: [CallDTO] {
        store.calls.filter {
            (query.isEmpty || $0.peer.contains(query) || store.displayName($0.peer).localizedCaseInsensitiveContains(query)) &&
            (filter == "全部" || (filter == "进行中" ? ["incoming", "dialing", "connecting", "active", "held"].contains($0.state) : ["ended", "failed", "rejected"].contains($0.state)))
        }.sorted { $0.startedAt > $1.startedAt }
    }
    var body: some View {
        CloudPage(title: "") {
            HStack(alignment: .top) {
                CloudPageHeading(title: "电话", subtitle: "你的号码，随时在身边").accessibilityIdentifier("home.title")
                NavigationLink { ContactsView(store: store) } label: {
                    Image(systemName: "person.crop.circle").font(.system(size: 24)).frame(width: 44, height: 44)
                }.accessibilityLabel("通讯录")
            }
            CloudSearchField(title: "搜索联系人或号码", text: $query)
            HStack(spacing: 8) {
                Circle().fill(store.gateways.contains(where: \.online) ? p.positive : p.subtle).frame(width: 6, height: 6)
                Text(store.gateways.contains(where: \.online) ? "云端已连接 · \(store.gateways.filter(\.online).count) 台设备在线" : "暂无在线设备")
                Spacer()
                if let date = store.lastSync { Text(date, style: .time).monospacedDigit() }
            }.font(.caption).foregroundStyle(p.subtle)
            if !store.contacts.isEmpty {
                CloudSectionHeading(title: "联系人")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 20) {
                        ForEach(Array(store.contacts.prefix(6))) { contact in
                            NavigationLink { ContactDetailView(store: store, contact: contact) } label: {
                                VStack(spacing: 8) {
                                    CloudAvatar(name: contact.name, size: 52)
                                    Text(contact.name).font(.caption).foregroundStyle(p.secondary).lineLimit(1)
                                }.frame(width: 56)
                            }.buttonStyle(.plain)
                        }
                        NavigationLink { ContactsView(store: store) } label: {
                            VStack(spacing: 8) {
                                Image(systemName: "person.2").frame(width: 52, height: 52).background(p.card, in: Circle())
                                Text("全部").font(.caption)
                            }.frame(width: 56)
                        }
                    }
                }
            }
            CloudSectionHeading(title: "最近通话", detail: "\(filtered.count) 条")
            Picker("通话筛选", selection: $filter) {
                ForEach(["全部", "进行中", "已结束"], id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented)
            if filtered.isEmpty {
                EmptyCloudView(title: store.calls.isEmpty ? "还没有通话记录" : "没有匹配的通话", message: store.calls.isEmpty ? "使用已配置的网关拨打或接听电话，记录会保存在这里" : "试试其他号码、姓名或筛选条件", symbol: "phone")
                if store.calls.isEmpty { Button("去拨号") { store.tab = 1 }.buttonStyle(PrimaryCloudButton()) }
            } else {
                CloudCard {
                    ForEach(filtered) { call in
                        NavigationLink { CallDetailView(store: store, call: call) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "phone").font(.system(size: 18)).foregroundStyle(p.tint)
                                    .frame(width: 40, height: 40).background(p.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(store.displayName(call.peer)).font(.body.weight(.medium)).foregroundStyle(p.text)
                                    Text(lineCaption(store, gateway: call.gatewayId, line: call.actualLineId)).font(.caption).foregroundStyle(p.subtle).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Text(Date(timeIntervalSince1970: call.startedAt / 1000), format: .dateTime.month().day()).font(.caption).foregroundStyle(p.subtle)
                                Image(systemName: "chevron.right").font(.system(size: 11, weight: .medium)).foregroundStyle(p.subtle)
                            }.padding(.vertical, 16).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if call.id != filtered.last?.id { Divider().overlay(p.separator).padding(.leading, 52) }
                    }
                }
            }
        }.toolbar(.hidden, for: .navigationBar).refreshable { await store.refresh() }
    }
}
@MainActor func lineCaption(_ store: CloudStore, gateway: String, line: String) -> String {
    guard let g = store.gateways.first(where: { $0.id == gateway }), let l = g.lines.first(where: { $0.id == line }) else { return "原线路暂不可用" }
    return "\(g.name) · SIM \(l.slotIndex + 1) · \(l.caption)"
}
struct LinePickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    let choices: [LineSelection]
    @Binding var selection: LineSelection?
    var onSelect: ((LineSelection) -> Void)? = nil
    var body: some View {
        CloudPage(title: "设备与号码选择") {
            if choices.isEmpty { EmptyCloudView(title: "没有可用线路", message: "请检查已配置网关的 SIM 卡和权限状态", symbol: "simcard") }
            ForEach(choices) { route in
                Button {
                    selection = route; onSelect?(route); dismiss()
                } label: {
                    CloudCard {
                        CloudRow(title: route.gateway.name, symbol: "iphone", value: route.gateway.online ? "在线" : "离线", disclosure: false)
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(route.line.numberText).font(.headline)
                                Text("SIM \(route.line.slotIndex + 1) · \(route.line.carrierName)").font(.caption).foregroundStyle(p.subtle)
                            }
                            Spacer()
                            if selection?.id == route.id { Image(systemName: "checkmark").foregroundStyle(p.tint) }
                        }.padding(.bottom, 16)
                    }
                }.buttonStyle(.plain)
            }
        }.navigationBarTitleDisplayMode(.inline)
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
    var body: some View {
        GeometryReader { geometry in
          let keySize = min(84.0, max(64.0, geometry.size.width / 5.2))
          ScrollView {
           VStack(spacing: 20) {
            Spacer(minLength: 8)
            VStack(spacing: 8) {
                Text("拨打号码").font(.subheadline).foregroundStyle(p.subtle)
                Text(store.dialedNumber.isEmpty ? " " : store.dialedNumber).font(.system(size: 34, weight: .light)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5).frame(minHeight: 44).accessibilityIdentifier("dial.number")
                Text(store.dialedNumber.isEmpty ? " " : store.displayName(store.dialedNumber)).font(.subheadline).foregroundStyle(p.positive)
            }.frame(maxWidth: .infinity).padding(.top, 12)
            NavigationLink { LinePickerView(choices: store.callLines, selection: $store.selectedCallLine) } label: {
                SelectedLineView(selection: store.selectedCallLine)
            }.buttonStyle(.plain).frame(maxWidth: 336).frame(maxWidth: .infinity).accessibilityIdentifier("dial.line")
            Spacer(minLength: 8)
            PhoneKeypad(keySize: keySize) { value in if store.dialedNumber.count < 32 { store.dialedNumber += value } }
            HStack(spacing: 20) {
                Button("清空") { store.dialedNumber = "" }.font(.caption).foregroundStyle(p.subtle).frame(width: 76, height: 76)
                Button { Task { await store.dial() } } label: {
                    Image(systemName: "phone.fill").font(.system(size: 28)).foregroundStyle(.white)
                        .frame(width: keySize, height: keySize).background(p.positive, in: Circle())
                }.disabled(store.busy || store.pendingDial != nil || store.dialedNumber.isEmpty || store.selectedCallLine?.gateway.online != true)
                    .opacity(store.dialedNumber.isEmpty || store.selectedCallLine?.gateway.online != true ? 0.45 : 1)
                    .accessibilityLabel("拨打电话").accessibilityIdentifier("dial.call")
                Button { if !store.dialedNumber.isEmpty { store.dialedNumber.removeLast() } } label: {
                    Image(systemName: "delete.left").font(.system(size: 24)).foregroundStyle(p.subtle).frame(width: 76, height: 76)
                }.accessibilityLabel("删除最后一位")
            }.frame(maxWidth: .infinity)
            if let status = store.statusMessage { Text(status).font(.footnote).foregroundStyle(p.subtle).frame(maxWidth: .infinity) }
            Spacer(minLength: 8)
           }.padding(.horizontal, 20).padding(.vertical, 12)
              .frame(maxWidth: 440).frame(minHeight: geometry.size.height).frame(maxWidth: .infinity)
          }.scrollBounceBehavior(.basedOnSize)
        }.background(p.background).toolbar(.hidden, for: .navigationBar)
    }
}
struct PhoneKeypad: View {
    @Environment(\.palette) private var p
    var allowsPlus = true
    var keySize: CGFloat = 76
    var onKey: (String) -> Void
    private let labels = ["", "ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ", "", "+", ""]
    private let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "*", "0", "#"]
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(keySize), spacing: 24), count: 3), spacing: 12) {
            ForEach(Array(keys.enumerated()), id: \.offset) { index, key in
                VStack(spacing: 2) {
                        Text(key).font(.system(size: 28, weight: .regular))
                        Text(labels[index]).font(.system(size: 10, weight: .medium)).frame(height: 12).foregroundStyle(p.subtle)
                    }.foregroundStyle(p.text).frame(width: keySize, height: keySize).background(p.input, in: Circle())
                        .overlay(Circle().strokeBorder(p.separator, lineWidth: 0.5))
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
        }.frame(maxWidth: .infinity)
    }
}
struct CallDetailView: View {
    @Bindable var store: CloudStore
    let call: CallDTO
    @State private var choosing = false
    @State private var route: LineSelection?
    var body: some View {
        CloudPage(title: "通话详情") {
            Text(store.displayName(call.peer)).font(.largeTitle.weight(.medium)).frame(maxWidth: .infinity).padding(.vertical, 24)
            CloudCard {
                CloudRow(title: "号码", symbol: "phone", value: call.peer, disclosure: false)
                CloudRow(title: "原线路", symbol: "simcard", value: lineCaption(store, gateway: call.gatewayId, line: call.actualLineId), disclosure: false)
                CloudRow(title: "时间", symbol: "clock", value: cloudDate(call.startedAt), disclosure: false)
            }
            Button("使用原线路回拨") {
                if let original = store.callbackRoute(call) { Task { await store.dial(peer: call.peer, route: original) } }
                else { choosing = true }
            }.buttonStyle(PrimaryCloudButton())
        }.navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $choosing) {
                NavigationStack { LinePickerView(choices: store.callLines.filter { $0.gateway.id == call.gatewayId }, selection: $route,
                    onSelect: { selected in Task { await store.dial(peer: call.peer, route: selected) } }) }
            }
    }
}
