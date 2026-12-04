import SwiftUI

// Contact cards share their hierarchy with Phone, rather than Settings forms.
struct NativeContactHeader: View {
    let name: String
    var number = ""
    @Environment(\.palette) private var p
    var body: some View {
        VStack(spacing: 12) {
            if PhoneNumberText.dialable(name) != nil {
                Image(systemName: "person.fill").font(.system(size: 44, weight: .regular))
                    .foregroundStyle(p.subtle).frame(width: 100, height: 100).background(p.input, in: Circle())
                    .accessibilityHidden(true)
            } else { CloudAvatar(name: name, size: 100) }
            Text(name).font(.system(.largeTitle, design: .default, weight: .regular))
                .multilineTextAlignment(.center).textSelection(.enabled)
            if !number.isEmpty && number != name {
                Text(number).font(.subheadline).foregroundStyle(p.subtle)
            }
        }.frame(maxWidth: .infinity).padding(.top, 8).padding(.bottom, 12)
    }
}

struct NativeContactAction: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @Environment(\.palette) private var p
    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 21, weight: .regular))
                Text(title).font(.caption)
            }.foregroundStyle(p.tint).frame(maxWidth: .infinity, minHeight: 66)
                .background(p.card, in: RoundedRectangle(cornerRadius: 14))
                .contentShape(RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain).accessibilityLabel(title)
    }
}

struct NativePhoneNumberRow: View {
    let number: String
    let action: () -> Void
    @Environment(\.palette) private var p
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text("电话").font(.subheadline).foregroundStyle(p.text)
                Text(number).font(.body).foregroundStyle(p.tint)
                PhoneLocationLabel(number: number)
            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).padding(.vertical, 2)
        }.contextMenu {
            Button("复制号码", systemImage: "doc.on.doc") { UIPasteboard.general.string = number }
        }
    }
}

struct PhoneLocationLabel: View {
    let number: String
    var body: some View {
        if let location = PhoneLocationDirectory.shared?.lookup(number) {
            Text(location.description).font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("phone.location")
        }
    }
}

struct ContactCallHistoryView: View {
    @Bindable var store: CloudStore
    let name: String
    let numbers: [String]
    @Environment(\.palette) private var p
    private var calls: [CallDTO] {
        let peers = Set(numbers.compactMap { PhoneLocationDirectory.mobile($0) ?? PhoneNumberText.dialable($0) })
        return store.calls.filter { call in
            (PhoneLocationDirectory.mobile(call.peer) ?? PhoneNumberText.dialable(call.peer)).map { peers.contains($0) } ?? false
        }.sorted { $0.startedAt > $1.startedAt }
    }
    var body: some View {
        List {
            if calls.isEmpty {
                ContentUnavailableView("还没有通话记录", systemImage: "phone", description: Text("与\(name)的 AirSIM 通话会显示在这里"))
                    .listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            ForEach(calls) { call in
                NavigationLink { CallDetailView(store: store, call: call) } label: {
                    NativeCallHistoryRow(call: call)
                }
            }.listRowBackground(p.card)
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background(p.background)
            .navigationTitle("通话记录").navigationBarTitleDisplayMode(.inline)
    }
}

struct NativeCallHistoryRow: View {
    let call: CallDTO
    @Environment(\.palette) private var p
    private var status: String {
        if call.terminalReason == "missed" { return "未接来电" }
        if call.activeAt != nil { return "已接通" }
        return call.state == "ended" ? "未接通" : "通话进行中"
    }
    private var duration: String? {
        guard let active = call.activeAt, let end = call.endedAt,
              active.isFinite, end.isFinite, end >= active else { return nil }
        return Duration.seconds((end - active) / 1000).formatted(.time(pattern: .minuteSecond))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Date(timeIntervalSince1970: call.startedAt / 1000), format: .dateTime.month().day().hour().minute())
                .font(.body).foregroundStyle(p.text)
            HStack(alignment: .firstTextBaseline) {
                Text(status).foregroundStyle(call.terminalReason == "missed" ? p.negative : p.subtle)
                if let duration { Text(duration).monospacedDigit().foregroundStyle(p.subtle) }
            }.font(.subheadline)
        }.padding(.vertical, 4)
    }
}
