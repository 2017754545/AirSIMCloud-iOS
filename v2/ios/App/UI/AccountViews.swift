import SwiftUI
import Contacts
import ContactsUI
import UserNotifications
import AVFAudio
import Speech

struct AccountView: View {
    @Bindable var store: CloudStore
    @State private var account = AccountManager()
    @AppStorage("cloud-v2-theme") private var themeName = "system"
    @Environment(\.palette) private var p
    var body: some View {
        Form {
            Section {
                NavigationLink { AccountSecurityView(store: store) } label: {
                    HStack(spacing: 16) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 60, weight: .ultraLight)).symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.gray).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(account.profile?.name ?? store.credentials?.session.principalId ?? "")
                                .font(.title2).foregroundStyle(.primary).lineLimit(1).accessibilityIdentifier("account.name")
                            Text("�˺Ű�ȫ���¼�豸").font(.footnote).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 8)
                }.accessibilityLabel("\(account.profile?.name ?? store.credentials?.session.principalId ?? "")���˺Ű�ȫ")
                    .accessibilityIdentifier("account.security")
            }
            Section("�豸����·") {
                NavigationLink { DevicesView(store: store) } label: {
                    NativeSettingsLabel(title: "�豸״̬", symbol: "iphone", value: "\(store.gateways.filter(\.online).count) ̨����", color: .gray)
                }.accessibilityIdentifier("account.devices")
                NavigationLink { LinePickerView(choices: store.callLines, selection: $store.selectedCallLine) } label: {
                    NativeSettingsLabel(title: "Ĭ�ϲ�����·", symbol: "phone", value: store.selectedCallLine?.line.caption ?? "δѡ��", color: .green)
                }
                NavigationLink { LinePickerView(choices: store.smsLines, selection: $store.selectedSMSLine, purpose: .sms) } label: {
                    NativeSettingsLabel(title: "Ĭ�϶�����·", symbol: "simcard", value: store.selectedSMSLine?.line.caption ?? "δѡ��", color: .green)
                }
            }
            Section("ͨ����Ӧ��") {
                NavigationLink { NotificationSettingsView() } label: {
                    NativeSettingsLabel(title: "֪ͨ��ϵͳȨ��", symbol: "hand.raised", color: .red)
                }.accessibilityIdentifier("account.permissions")
                NavigationLink { VoicemailInboxView(store: store) } label: {
                    NativeSettingsLabel(title: "��������", symbol: "recordingtape", value: "�����ڴ� iPhone", color: .blue)
                }.accessibilityIdentifier("account.voicemail")
                NavigationLink { RecordingsView(store: store) } label: {
                    NativeSettingsLabel(title: "ͨ��¼��", symbol: "waveform", value: "�����ڴ� iPhone", color: .orange)
                }
                NavigationLink { ContactsView(store: store) } label: {
                    NativeSettingsLabel(title: "ͨѶ¼", symbol: "person.2", color: .gray)
                }
                NavigationLink { AppearanceView() } label: {
                    NativeSettingsLabel(title: "���", symbol: "paintpalette", value: CloudTheme.restored(themeName).name, color: .blue)
                }.accessibilityIdentifier("account.appearance")
            }
            Section("֧��") {
                NavigationLink { ConnectionView(store: store) } label: {
                    NativeSettingsLabel(title: "����ƶ�����", symbol: "cloud", color: .blue)
                }.accessibilityIdentifier("account.connection")
                NavigationLink { HelpView() } label: {
                    NativeSettingsLabel(title: "��������", symbol: "questionmark.circle", color: .blue)
                }.accessibilityIdentifier("account.help")
            }
        }.environment(\.nativeSettings, true).scrollContentBackground(.hidden).background(p.background).navigationTitle("�ҵ�")
            .navigationDestination(isPresented: $store.openVoicemailInbox) { VoicemailInboxView(store: store) }
            .task { if !store.previewMode { await account.loadProfile(store) } }
    }
}
struct AppearanceView: View {
    @AppStorage("cloud-v2-theme") private var themeName = "system"
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        Form {
            Section {
                HStack(spacing: 32) {
                    appearanceChoice(.light)
                    appearanceChoice(.dark)
                }.frame(maxWidth: .infinity).padding(.vertical, 16)
                Toggle("�Զ�", isOn: Binding(get: { CloudTheme.restored(themeName) == .system },
                    set: { themeName = $0 ? "system" : (colorScheme == .dark ? "dark" : "light") }))
                    .accessibilityIdentifier("theme.system")
            } footer: { Text("�Զ�ʱ���� iPhone ��ϵͳ����л�ǳɫ����ɫ���ֺš��ԱȶȺ�͸������ѭϵͳ���á�") }
        }.navigationTitle("���").navigationBarTitleDisplayMode(.inline)
    }
    private func appearanceChoice(_ theme: CloudTheme) -> some View {
        let selected = CloudTheme.restored(themeName).resolved(for: colorScheme) == theme
        let palette = theme.palette
        return Button { themeName = theme.rawValue } label: {
            VStack(spacing: 12) {
                VStack(spacing: 10) {
                    Capsule().fill(palette.text).frame(width: 28, height: 6).padding(.top, 8)
                    Spacer(minLength: 0)
                    ForEach(0..<3) { _ in
                        HStack(spacing: 6) {
                            Circle().fill(palette.tint).frame(width: 10, height: 10)
                            Capsule().fill(palette.input).frame(height: 5)
                        }
                    }
                    Spacer(minLength: 0)
                    Capsule().fill(palette.input).frame(height: 14)
                }.padding(10).frame(width: 88, height: 160)
                    .background(palette.card, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.gray.opacity(0.4), lineWidth: 1))
                    .accessibilityHidden(true)
                Text(theme.name).foregroundStyle(.primary)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected ? Color.accentColor : .secondary)
            }.frame(minWidth: 112)
        }.buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel(theme.name).accessibilityIdentifier("theme.\(theme.rawValue)")
            .accessibilityValue(selected ? "��ѡ��" : "δѡ��")
    }
}
struct DevicesView: View {
    @Bindable var store: CloudStore
    var body: some View {
        NativeSettingsPage(title: "�豸״̬") {
            if store.gateways.isEmpty { EmptyCloudView(title: "��������������", message: "����˽�˷���˵��豸��Ȩ���������״̬", symbol: "iphone") }
            ForEach(store.gateways) { gateway in
                NavigationLink { GatewayDetailView(store: store, gatewayID: gateway.id) } label: { NativeValueRow(title: gateway.name, value: gateway.online ? "����" : "����") }
            }
        }.refreshable { await store.refresh() }
    }
}
struct GatewayDetailView: View {
    @Bindable var store: CloudStore
    let gatewayID: String
    var body: some View {
        NativeSettingsPage(title: "�豸�� SIM ��Ϣ") {
            if let gateway = store.gateways.first(where: { $0.id == gatewayID }) {
                Section {
                    NativeValueRow(title: "�豸", value: gateway.name)
                    NativeValueRow(title: "�ƶ�״̬", value: gateway.online ? "����" : "����")
                    NativeValueRow(title: "�豸����", value: gateway.kind == "u30air" ? "U30 Air" : "Android ����")
                    NativeValueRow(title: "����ϱ�", value: gateway.lastSeenAt.map { cloudDate($0) } ?? "��δ�ϱ�")
                }
                ForEach(gateway.lines) { line in
                    Section {
                        NativeValueRow(title: "SIM \(line.slotIndex + 1)", value: line.numberText)
                        NativeValueRow(title: "��Ӫ��", value: line.carrierName.isEmpty ? "��Ӫ��δ�ϱ�" : line.carrierName)
                        NativeValueRow(title: "�绰", value: line.callCapable ? "����" : "������")
                        NativeValueRow(title: "����", value: line.smsCapable ? "����" : "������")
                    }
                }
            } else {
                EmptyCloudView(title: "�����Ѳ�����", message: "�����豸�б���鵱ǰ��Ȩ������״̬", symbol: "iphone.slash")
            }
        }.navigationBarTitleDisplayMode(.inline)
    }
}
struct SessionDetailView: View {
    let store: CloudStore
    var body: some View {
        NativeSettingsPage(title: "���豸�Ự") {
            Section {
                NativeValueRow(title: "�豸", value: "iPhone")
                NativeValueRow(title: "����ʱ��", value: store.credentials.map { cloudDate($0.session.absoluteExpiresAt) } ?? "��δȷ��")
                NativeValueRow(title: "���ֵ�¼", value: store.credentials?.refreshExpiresAt != nil ? "�ѿ���" : "δ����")
                if let expiry = store.credentials?.refreshExpiresAt {
                    NativeValueRow(title: "�豸��Ȩ����", value: cloudDate(expiry))
                }
            }
            Text("��¼ƾ���� iPhone Կ�״����棬���ޱ��豸ʹ��").font(.footnote)
        }.navigationBarTitleDisplayMode(.inline)
    }
}
struct ConnectionView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @State private var checking = false
    @State private var checkedAt: Date?
    @State private var result: String?
    @State private var elapsed: Double?
    @State private var succeeded = false
    var body: some View {
        NativeSettingsPage(title: "����ƶ�����") {
            Section {
                NativeValueRow(title: "�ƶ˵�ַ", value: "demo.example.com")
                NativeValueRow(title: "�������", value: "HTTPS")
                NativeValueRow(title: "���ͬ��", value: store.lastSync.map { cloudDate($0.timeIntervalSince1970 * 1000) } ?? "��δͬ��")
            }
            Button {
                checking = true; result = nil; elapsed = nil
                Task {
                    let start = Date()
                    succeeded = await store.refresh()
                    elapsed = Date().timeIntervalSince(start) * 1000; checkedAt = Date()
                    result = succeeded ? "�����������豸��ͨ���Ͷ�����ͬ��" : "���ʧ�ܣ������������Ӻ�����"
                    checking = false
                }
            } label: {
                HStack { if checking { ProgressView() }; Text(checking ? "���ڼ�����ӡ�" : "�������") }
            }.buttonStyle(.borderless).disabled(checking).accessibilityIdentifier("connection.check")
            if let result {
                Label(result, systemImage: succeeded ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundStyle(succeeded ? p.positive : p.negative).accessibilityIdentifier("connection.result")
                Section {
                    NativeValueRow(title: "���ʱ��", value: checkedAt.map { $0.formatted(date: .omitted, time: .standard) } ?? "")
                    NativeValueRow(title: "ͬ����ʱ", value: elapsed.map { String(format: "%.0f ms", $0) } ?? "")
                    NativeValueRow(title: "��������", value: "\(store.gateways.filter(\.online).count) / \(store.gateways.count)")
                    NativeValueRow(title: "������·", value: "\(store.callLines.count) ���绰 �� \(store.smsLines.count) ������")
                }
            }
        }.navigationBarTitleDisplayMode(.inline)
    }
}
struct HelpView: View {
    var body: some View {
        NativeSettingsPage(title: "��������") {
            Section {
                NavigationLink { GuideView(title: "��¼���˺�", text: "�����û������������֤����ǰ��λ���롣��¼���ʹ���˺�����Ȩ�������� SIM���״δ�Ӧ�û�����������˷��֪ͨȨ�ޣ����ڡ��ҵ� �� ֪ͨ��ϵͳȨ�ޡ������Ȩ״̬��") } label: { NativeSettingsLabel(title: "��¼���˺�", symbol: "person.fill", color: .gray) }
                NavigationLink { GuideView(title: "�绰��ѡ��", text: "����ǰѡ���豸�� SIM�����ͨ���ز�ʹ�ü�¼�е�ԭ������ SIM��ԭ��·������ʱ������ȷѡ��������·�������Զ�������һ�ſ���") } label: { NativeSettingsLabel(title: "�绰��ѡ��", symbol: "phone.fill", color: .green) }
                NavigationLink { GuideView(title: "������֪ͨ", text: "����ͨ����ѡ���ص� SIM ���͡�ϵͳ���ܷ��Ͳ������Է��յ�������ϵͳ֪ͨ���յ����¶��ſ���ʾ���ѡ�") } label: { NativeSettingsLabel(title: "������֪ͨ", symbol: "message.fill", color: .green) }
            }
        }
    }
}
struct GuideView: View {
    let title: String
    let text: String
    var body: some View { NativeSettingsPage(title: title) { Text(text).font(.body).lineSpacing(6) }.navigationBarTitleDisplayMode(.inline) }
}
struct AboutView: View {
    @Bindable var store: CloudStore
    var body: some View {
        NativeSettingsPage(title: "����") {
            VOXORAIntroduction()
            Section {
                NativeValueRow(title: "VOXORA", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "�C") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "�C"))")
                NativeValueRow(title: "��;", value: "˽���Ƶ绰�����")
                NativeValueRow(title: "���ߺŶο�", value: "497,210 ��")
                NavigationLink("��������") { SoftwareUpdateView(store: store) }
                    .accessibilityIdentifier("account.updates")
            }
            Section {} footer: { Text("����������Ӫ�̰��Ŷο�ƥ�䣬������ʵʱλ�ã�Я��ת������Ӫ�̿��ܲ�ͬ") }
            Section {} footer: { Text("UI ���ղο� unslop �� Damir Sokolovsky (@heydamir)��CC BY 4.0").font(.caption) }
        }.navigationBarTitleDisplayMode(.inline)
    }
}
struct NotificationSettingsView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var notifications = "�����"
    @State private var microphone = "�����"
    @State private var speech = "�����"
    var body: some View {
        NativeSettingsPage(title: "֪ͨ��ϵͳȨ��") {
            Section {
                NativeValueRow(title: "֪ͨ", value: notifications)
                NativeValueRow(title: "��˷�", value: microphone)
                NativeValueRow(title: "����ʶ��", value: speech)
            }
            Section {
            Button("�������������֪ͨ") {
                Task {
                    do {
                        if try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) {
                            UIApplication.shared.registerForRemoteNotifications()
                        }
                    } catch { notifications = "��ʱ�޷���ȡȨ��" }
                    await updatePermissions()
                }
            }.buttonStyle(.borderless)
            Button("����ͨ��ʹ����˷�") {
                Task { _ = await AVAudioApplication.requestRecordPermission(); await updatePermissions() }
            }.buttonStyle(.borderless)
            Button("��ϵͳ����") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.buttonStyle(.borderless)
            } footer: { Text("�绰��Ҫ��˷�Ȩ�ޡ����������������Ҫ����֪ͨ��ͨѶ¼Ȩ�޽����ڱ�������ƥ�䡣") }
        }.navigationBarTitleDisplayMode(.inline).task { await updatePermissions() }
            .onChange(of: phase) { _, value in if value == .active { Task { await updatePermissions() } } }
    }
    private func updatePermissions() async {
        // UNNotificationSettings is not Sendable in the iOS 18 SDK. Transfer only its scalar status.
        let raw: Int = await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { @Sendable settings in
                continuation.resume(returning: settings.authorizationStatus.rawValue)
            }
        }
        switch UNAuthorizationStatus(rawValue: raw) ?? .notDetermined {
        case .authorized, .provisional, .ephemeral: notifications = "������"
        case .denied: notifications = "δ����"
        default: notifications = "��δ����"
        }
        switch AVAudioApplication.shared.recordPermission {
        case .granted: microphone = "������"
        case .denied: microphone = "δ����"
        default: microphone = "��δ����"
        }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: speech = "������"
        case .denied, .restricted: speech = "������"
        default: speech = "��δ����"
        }
    }
}
struct ContactsView: View {
    @Bindable var store: CloudStore
    @State private var query = ""
    @State private var manageAccess = false
    @State private var selectedContact: LocalContact?
    @Environment(\.palette) private var p
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    private var matches: [LocalContact] {
        store.contacts.filter { $0.matches(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var groups: [(key: String, contacts: [LocalContact])] {
        let buckets = Dictionary(grouping: matches) { contact in
            let latin = contact.name.applyingTransform(.toLatin, reverse: false)?
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).uppercased() ?? contact.name
            let first = String(latin.prefix(1))
            return first.range(of: "[A-Z]", options: .regularExpression) == nil ? "#" : first
        }
        return buckets.keys.sorted { $0 == "#" ? false : ($1 == "#" ? true : $0 < $1) }
            .map { (key: $0, contacts: buckets[$0] ?? []) }
    }
    var body: some View {
        List {
            if store.contactPermission == .limited || store.contactPermission == .denied || store.contactPermission == .restricted {
                Section {
                    if store.contactPermission == .limited { Button("���ӿɷ��ʵ���ϵ��") { manageAccess = true } }
                    Button("��ͨѶ¼Ȩ������") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                }
            }
            if store.loadingContacts { ProgressView("���ڶ�ȡͨѶ¼��") }
            if let message = store.contactMessage { Text(message).font(.footnote).foregroundStyle(p.subtle) }
            if store.contacts.isEmpty && !store.loadingContacts {
                EmptyCloudView(title: "ͨѶ¼", message: "�������ʺ󣬿��ڱ���ƥ������������ѡ�����", symbol: "person.crop.rectangle.stack")
                Button("��ȡͨѶ¼") { Task { await store.loadContacts() } }
            } else if matches.isEmpty {
                ContentUnavailableView("û��ƥ�����ϵ��", systemImage: "magnifyingglass", description: Text("�����������������"))
            }
            ForEach(groups, id: \.key) { group in
                Section(group.key) {
                    ForEach(group.contacts) { contact in
                        Button { selectedContact = contact } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(contact.name).font(.body.weight(.medium))
                                if contact.numbers.count == 1, let number = contact.numbers.first { PhoneLocationLabel(number: number) }
                            }.padding(.vertical, 4)
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("contact.\(contact.id)")
                    }
                }.nativeSectionIndex(group.key)
            }
            if !matches.isEmpty { Text("\(store.contacts.count) λ��ϵ��").font(.footnote).foregroundStyle(p.subtle).frame(maxWidth: .infinity) }
        }.listStyle(.plain).scrollContentBackground(.hidden).background(p.card)
            .navigationTitle("��ϵ��").searchable(text: $query, prompt: "�������������")
            .navigationDestination(item: $selectedContact) { ContactDetailView(store: store, contact: $0) }
            .task { if !store.previewMode && store.contactPermission != .notDetermined { await store.loadContacts() } }
            .refreshable { await store.loadContacts() }
            .onChange(of: phase) { _, value in if value == .active && !store.previewMode { Task { await store.loadContacts() } } }
            .contactAccessPicker(isPresented: $manageAccess) { _ in Task { await store.loadContacts() } }
    }
}
private struct ContactMessageDraft: Identifiable {
    let peer: String
    var id: String { peer }
}
private enum ContactAction: Equatable { case phone, message }
struct ContactDetailView: View {
    @Bindable var store: CloudStore
    @State private var contactActions = NativeContactActions()
    let contact: LocalContact
    private var resolved: LocalContact { store.contacts.first { $0.id == contact.id } ?? contact }
    @State private var detailTab = 0
    @State private var headerVisible = true
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss
    @State private var choosingAction: ContactAction?
    @State private var messageDraft: ContactMessageDraft?
    @State private var invalidNumber = false
    private func perform(_ action: ContactAction, number: String) {
        guard let peer = PhoneNumberText.dialable(number) else { invalidNumber = true; return }
        if action == .phone { store.dialedNumber = peer; store.tab = 1; dismiss() }
        else { messageDraft = ContactMessageDraft(peer: peer) }
    }
    private func choose(_ action: ContactAction) {
        if resolved.numbers.count == 1, let number = resolved.numbers.first { perform(action, number: number) }
        else { choosingAction = action }
    }
    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    NativeContactHeader(name: resolved.name, number: resolved.numbers.count == 1 ? resolved.numbers[0] : "")
                        .onScrollVisibilityChange(threshold: 0.2) { headerVisible = $0 }
                    HStack(spacing: 28) {
                        NativeContactAction(title: "��Ϣ", symbol: "message.fill") { choose(.message) }
                        NativeContactAction(title: "����", symbol: "phone.fill") { choose(.phone) }
                    }.frame(maxWidth: .infinity).nativeCallGroup().disabled(resolved.numbers.isEmpty)
                }.padding(.bottom, 4)
            }.listRowBackground(Color.clear).listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0))
            Section {
                Picker("��ϵ������", selection: $detailTab) { Text("��ϸ��Ϣ").tag(0); Text("��������").tag(1) }.pickerStyle(.segmented)
            }.listRowBackground(Color.clear).listRowSeparator(.hidden)
            if detailTab == 1 {
                Section { VoicemailContactRows(store: store, numbers: resolved.numbers) }
            } else {
            Section {
                ForEach(resolved.numbers, id: \.self) { number in
                    NativePhoneNumberRow(number: number) { perform(.phone, number: number) }
                }
                if resolved.numbers.isEmpty { Text("����ϵ��û�е绰����").foregroundStyle(p.subtle) }
            }.listRowBackground(p.card)
            Section {
                NavigationLink {
                    ContactCallHistoryView(store: store, name: resolved.name, numbers: resolved.numbers)
                } label: { Text("ͨ����¼") }
                    .accessibilityIdentifier("contact.history")
            } footer: { Text("�����룬�ڲ��ż���ȷ�Ϻ�ʹ�� VOXORA ����") }
                .listRowBackground(p.card)
            NativeContactManagementSection(actions: contactActions, name: resolved.name, numbers: resolved.numbers, contactID: resolved.id)
            }
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background(NativeContactBackdrop())
            .modifier(NativeContactPresentation(actions: contactActions, store: store))
            .navigationTitle(headerVisible ? "" : resolved.name).navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("ѡ�����", isPresented: Binding(get: { choosingAction != nil }, set: { if !$0 { choosingAction = nil } })) {
                let selectedAction = choosingAction
                ForEach(resolved.numbers, id: \.self) { number in
                    Button(number) { if let action = selectedAction { choosingAction = nil; perform(action, number: number) } }
                }
                Button("ȡ��", role: .cancel) { choosingAction = nil }
            }
            .alert("��ȷ�ϵ绰����", isPresented: $invalidNumber) {
                Button("��", role: .cancel) {}
            } message: { Text("�˺�������ݲ�֧�ֵ���ͣ���ֻ����ַ������ڲ��ż����ֶ�ȷ�Ϻ��룬���Ⲧ���������롣") }
            .sheet(item: $messageDraft) { draft in
                NavigationStack {
                    ComposeSMSView(store: store, initialPeer: draft.peer)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("ȡ��") { messageDraft = nil } } }
                }
            }
    }
}
