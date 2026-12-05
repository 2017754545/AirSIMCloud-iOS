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
            Text(name).font(.system(.largeTitle, design: .default, weight: .semibold))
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
                Text("�绰").font(.subheadline).foregroundStyle(p.text)
                Text(number).font(.body).foregroundStyle(p.tint)
                PhoneLocationLabel(number: number)
            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).padding(.vertical, 2)
        }.contextMenu {
            Button("���ƺ���", systemImage: "doc.on.doc") { UIPasteboard.general.string = number }
        }
    }
}

struct PhoneLocationLabel: View {
    let number: String
    var font: Font = .caption
    @Environment(\.palette) private var p
    var body: some View {
        if let label = PhoneLocationDirectory.label(number.replacingOccurrences(of: "*", with: "0")) {
            Text(label).font(font).foregroundStyle(p.subtle)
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
                ContentUnavailableView("��û��ͨ����¼", systemImage: "phone", description: Text("��\(name)�� VOXORA ͨ������ʾ������"))
                    .listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            ForEach(calls) { call in
                NativeCallHistoryRow(call: call)
            }.listRowBackground(p.card)
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background(p.background)
            .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { VStack(spacing: 2) { Text(name).font(.headline); Text("ͨ����¼").font(.subheadline).foregroundStyle(.secondary) } } }
    }
}

struct NativeCallHistoryRow: View {
    let call: CallDTO
    @Environment(\.palette) private var p
    private var status: String {
        if call.isVoicemail { return "��������" }
        if call.terminalReason == "missed" { return "δ������" }
        if call.activeAt != nil { return "�ѽ�ͨ" }
        return call.state == "ended" ? "δ��ͨ" : "ͨ��������"
    }
    private var duration: String? {
        guard let active = call.activeAt, let end = call.endedAt,
              active.isFinite, end.isFinite, end >= active else { return nil }
        return Duration.seconds((end - active) / 1000).formatted(.time(pattern: .minuteSecond))
    }
    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Text(call.direction == "incoming" ? "����" : call.direction == "outgoing" ? "ȥ��" : "ͨ��").foregroundStyle(p.text)
                Text(duration ?? status).font(.subheadline).foregroundStyle(call.terminalReason == "missed" ? p.negative : p.subtle)
            }
            Spacer(minLength: 12)
            Text(Date(timeIntervalSince1970: call.startedAt / 1000), format: .dateTime.month().day().hour().minute())
                .font(.body).foregroundStyle(p.subtle).multilineTextAlignment(.trailing)
        }.padding(.vertical, 8)
    }
}
