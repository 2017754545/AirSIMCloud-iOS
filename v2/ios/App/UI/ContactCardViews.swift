import SwiftUI

// Contact cards share their hierarchy with Phone, rather than Settings forms.
struct NativeContactHeader: View {
    let name: String
    var number = ""
    var lineLabel = ""
    @Environment(\.palette) private var p
    var body: some View {
        VStack(spacing: 14) {
            NativeContactAvatar(size: 240).padding(.bottom, 16)
            if !lineLabel.isEmpty {
                Label(lineLabel, systemImage: "simcard").font(.subheadline).foregroundStyle(p.secondary)
                    .multilineTextAlignment(.center)
            }
            Text(name).font(.system(.title2, design: .default, weight: .semibold))
                .multilineTextAlignment(.center).textSelection(.enabled)
            if !number.isEmpty && number != name {
                Text(number).font(.subheadline).foregroundStyle(p.subtle)
            }
            PhoneLocationLabel(number: number.isEmpty ? name : number)
        }.frame(maxWidth: .infinity).padding(.top, 20).padding(.bottom, 16)
    }
}

// A neutral contact poster, shared by Phone and Messages when no photo is available.
struct NativeContactAvatar: View {
    var size: CGFloat = 48
    var body: some View {
        Image(systemName: "person.fill").resizable().scaledToFit()
            .frame(width: size * 0.64, height: size * 0.72).offset(y: size * 0.18)
            .frame(width: size, height: size).foregroundStyle(.white)
            .background(LinearGradient(colors: [Color(hex: 0xa9bddb), Color(hex: 0x737fab)],
                startPoint: .top, endPoint: .bottom), in: Circle())
            .clipShape(Circle()).accessibilityHidden(true)
    }
}

struct NativeContactBackdrop: View {
    @Environment(\.palette) private var p
    var body: some View {
        LinearGradient(colors: [p.tint.opacity(0.12), p.background], startPoint: .top, endPoint: .bottom)
            .background(p.background).ignoresSafeArea()
    }
}

struct NativeContactAction: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @Environment(\.palette) private var p
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 27, weight: .regular))
                .foregroundStyle(p.tint).frame(width: 68, height: 68).nativeCallSurface()
                .contentShape(Circle())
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
    var font: Font = .caption
    @Environment(\.palette) private var p
    @Environment(\.phoneLookup) private var lookup
    var body: some View {
        // Keep a concrete view alive before the first result exists. An empty
        // Group has no appearing child to start its lookup task.
        ZStack(alignment: .leading) {
            Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            if let label = PhoneLocationDirectory.label(number) ?? lookup?.label(number) {
                Text(label).font(font).foregroundStyle(p.subtle)
                    .accessibilityIdentifier("phone.location")
            }
        }.task(id: number + (lookup?.identity ?? "") + String(lookup?.enabled ?? false)) {
            await lookup?.load(number)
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
                ContentUnavailableView("还没有通话记录", systemImage: "phone", description: Text("与\(name)的 Voxora 通话会显示在这里"))
                    .listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            ForEach(calls) { call in
                NativeCallHistoryRow(call: call)
                    .modifier(CallHistoryDeleteActions(store:store,call:call))
                    .deleteDisabled(call.state != "ended" || store.deletingHistory)
            }.onDelete { indices in
                let selected=indices.compactMap { calls.indices.contains($0) ? calls[$0] : nil }
                Task { await store.deleteHistory(calls:selected) }
            }.listRowBackground(p.card)
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background(p.background)
            .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.topBarTrailing) { EditButton() } }
            .toolbar { ToolbarItem(placement: .principal) { VStack(spacing: 2) { Text(name).font(.headline); Text("通话记录").font(.subheadline).foregroundStyle(.secondary) } } }
    }
}

struct NativeCallHistoryRow: View {
    let call: CallDTO
    @Environment(\.palette) private var p
    private var status: String {
        if call.isVoicemail { return "语音留言" }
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
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Text(call.direction == "incoming" ? "来电" : call.direction == "outgoing" ? "去电" : "通话").foregroundStyle(p.text)
                Text(duration ?? status).font(.subheadline).foregroundStyle(call.terminalReason == "missed" ? p.negative : p.subtle)
            }
            Spacer(minLength: 12)
            Text(Date(timeIntervalSince1970: call.startedAt / 1000), format: .dateTime.month().day().hour().minute())
                .font(.body).foregroundStyle(p.subtle).multilineTextAlignment(.trailing)
        }.padding(.vertical, 8)
    }
}
