import SwiftUI
@preconcurrency import Contacts
@preconcurrency import ContactsUI
import CoreTransferable
import UniformTypeIdentifiers

// Write to system Contacts only after the user confirms Done; Cancel keeps the store unchanged.
fileprivate struct EditableContact: Identifiable {
    let id = UUID()
    let contact: CNContact
    let existing: Bool
}
private struct ContactShare: Transferable, Sendable {
    let name: String
    let numbers: [String]
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .vCard) { value in
            let contact = CNMutableContact(); contact.givenName = value.name
            contact.phoneNumbers = value.numbers.map { CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: $0)) }
            return try CNContactVCardSerialization.data(with: [contact])
        }.suggestedFileName("联系人.vcf")
    }
}
private actor ContactEditorLoader {
    struct Value: @unchecked Sendable { let contact: CNContact }
    struct Keys: @unchecked Sendable { let value: any CNKeyDescriptor }
    func save(_ value: Value, existing: Bool) throws {
        guard let contact = value.contact.mutableCopy() as? CNMutableContact else { throw CocoaError(.validationMissingMandatoryProperty) }
        let request = CNSaveRequest()
        if existing { request.update(contact) } else { request.add(contact, toContainerWithIdentifier: nil) }
        try CNContactStore().execute(request)
    }
    func load(identifier: String, adding number: String?, keys: Keys) throws -> Value {
        let contact = try CNContactStore().unifiedContact(withIdentifier: identifier,
            keysToFetch: [keys.value])
        guard let mutable = contact.mutableCopy() as? CNMutableContact else { throw CocoaError(.validationMissingMandatoryProperty) }
        if let number, let canonical = PhoneNumberText.dialable(number), !mutable.phoneNumbers.contains(where: {
            (PhoneLocationDirectory.mobile($0.value.stringValue) ?? PhoneNumberText.dialable($0.value.stringValue)) ==
            (PhoneLocationDirectory.mobile(canonical) ?? canonical)
        }) { mutable.phoneNumbers.append(CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: canonical))) }
        return Value(contact: mutable.copy() as! CNContact)
    }
}
@Observable @MainActor final class NativeContactActions {
    fileprivate var editor: EditableContact?
    var picking = false
    var pickedIdentifier: String?
    var addingNumber: String?
    var error: String?
    var loading = false
    private func authorize() async throws {
        if CNContactStore.authorizationStatus(for: .contacts) == .notDetermined {
            _ = try await CNContactStore().requestAccess(for: .contacts)
        }
        let status = CNContactStore.authorizationStatus(for: .contacts)
        guard status == .authorized || status == .limited else {
            throw CocoaError(.userCancelled)
        }
    }
    func create(numbers: [String]) {
        guard !loading else { return }; loading = true
        Task {
            defer { loading = false }
            do {
                try await authorize()
                let contact = CNMutableContact()
                contact.phoneNumbers = numbers.map { CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: $0)) }
                editor = EditableContact(contact: contact.copy() as! CNContact, existing: false)
            } catch { self.error = "请在系统设置中允许 Voxora 访问联系人，再新建联系人。" }
        }
    }
    func open(_ identifier: String, adding number: String?) {
        guard !loading else { return }; loading = true
        Task {
            defer { loading = false }
            do {
                try await authorize()
                let value = try await ContactEditorLoader().load(identifier: identifier, adding: number, keys: .init(value: CNContactViewController.descriptorForRequiredKeys()))
                editor = EditableContact(contact: value.contact, existing: true)
            } catch { self.error = "请检查此联系人的访问权限；未更改通讯录中的任何内容。" }
        }
    }
}
struct NativeContactManagementSection: View {
    @Environment(\.palette) private var p
    @Bindable var actions: NativeContactActions
    let name: String
    let numbers: [String]
    var contactID: String? = nil
    var body: some View {
        Section {
            if let contactID {
                Button("编辑联系人") { actions.open(contactID, adding: nil) }.accessibilityIdentifier("contact.edit")
            } else {
                Button("添加姓名") { actions.create(numbers: numbers) }.accessibilityIdentifier("contact.addName")
            }
        }.listRowBackground(p.card.opacity(0.82))
        Section {
            ShareLink(item: ContactShare(name: contactID == nil ? "" : name, numbers: numbers), preview: SharePreview(name)) {
                Text("共享联系人")
            }.accessibilityIdentifier("contact.share")
            if contactID == nil {
                Button("新建联系人") { actions.create(numbers: numbers) }.accessibilityIdentifier("contact.create")
                Button("添加到现有联系人") { actions.addingNumber = numbers.first; actions.picking = true }.disabled(numbers.isEmpty)
                    .accessibilityIdentifier("contact.addExisting")
            }
            if actions.loading { ProgressView("正在读取联系人") }
        }.disabled(actions.loading).listRowBackground(p.card.opacity(0.82))
    }
}
// Present from the stable list root, never from a recyclable Form/Section row.
struct NativeContactPresentation: ViewModifier {
    @Bindable var actions: NativeContactActions
    let store: CloudStore
    func body(content: Content) -> some View {
        content.sheet(item: $actions.editor, onDismiss: { if !store.previewMode { Task { await store.loadContacts() } } }) { value in
            NativeContactEditor(value: value) { actions.editor = nil }
                .ignoresSafeArea(.container, edges: .bottom)
        }
        .sheet(isPresented: $actions.picking, onDismiss: {
            if let id = actions.pickedIdentifier {
                actions.pickedIdentifier = nil
                actions.open(id, adding: actions.addingNumber)
            }
            actions.addingNumber = nil
        }) {
            NativeExistingContactPicker(store: store) { id in actions.pickedIdentifier = id; actions.picking = false }
        }
        .alert("无法打开联系人", isPresented: Binding(get: { actions.error != nil }, set: { if !$0 { actions.error = nil } })) {
            Button("好", role: .cancel) { actions.error = nil }
        } message: { Text(actions.error ?? "") }
    }
}
struct ContactEditDraft {
    struct Entry: Identifiable {
        var id = UUID()
        var nativeID: String? = nil
        var label: String
        var value: String
    }
    var givenName, middleName, familyName, nickname, organization, jobTitle: String
    var phones: [Entry]
    var emails: [Entry]
    init(contact: CNContact) {
        givenName = contact.isKeyAvailable(CNContactGivenNameKey) ? contact.givenName : ""
        middleName = contact.isKeyAvailable(CNContactMiddleNameKey) ? contact.middleName : ""
        familyName = contact.isKeyAvailable(CNContactFamilyNameKey) ? contact.familyName : ""
        nickname = contact.isKeyAvailable(CNContactNicknameKey) ? contact.nickname : ""
        organization = contact.isKeyAvailable(CNContactOrganizationNameKey) ? contact.organizationName : ""
        jobTitle = contact.isKeyAvailable(CNContactJobTitleKey) ? contact.jobTitle : ""
        phones = contact.isKeyAvailable(CNContactPhoneNumbersKey) ? contact.phoneNumbers.map {
            Entry(nativeID: $0.identifier, label: $0.label ?? CNLabelPhoneNumberMobile, value: $0.value.stringValue)
        } : []
        emails = contact.isKeyAvailable(CNContactEmailAddressesKey) ? contact.emailAddresses.map {
            Entry(nativeID: $0.identifier, label: $0.label ?? CNLabelOther, value: $0.value as String)
        } : []
    }
    var hasContent: Bool {
        [givenName,middleName,familyName,nickname,organization,jobTitle].contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            || (phones + emails).contains { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    func applying(to original: CNContact) -> CNMutableContact {
        let contact = original.mutableCopy() as! CNMutableContact
        contact.givenName = givenName; contact.middleName = middleName; contact.familyName = familyName
        contact.nickname = nickname; contact.organizationName = organization; contact.jobTitle = jobTitle
        let priorPhones = original.isKeyAvailable(CNContactPhoneNumbersKey) ? original.phoneNumbers : []
        let priorEmails = original.isKeyAvailable(CNContactEmailAddressesKey) ? original.emailAddresses : []
        contact.phoneNumbers = phones.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map { entry in
            let value = CNPhoneNumber(stringValue: entry.value.trimmingCharacters(in: .whitespacesAndNewlines))
            return priorPhones.first { $0.identifier == entry.nativeID }?.settingLabel(entry.label).settingValue(value)
                ?? CNLabeledValue(label: entry.label, value: value)
        }
        contact.emailAddresses = emails.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map { entry in
            let value = entry.value.trimmingCharacters(in: .whitespacesAndNewlines) as NSString
            return priorEmails.first { $0.identifier == entry.nativeID }?.settingLabel(entry.label).settingValue(value)
                ?? CNLabeledValue(label: entry.label, value: value)
        }
        return contact
    }
}
private struct NativeContactEditor: View {
    let value: EditableContact
    let completed: () -> Void
    @State private var draft: ContactEditDraft
    @State private var saving = false
    @State private var error: String?
    private enum Field: Hashable { case family, given, middle, nickname, company, job, phone(UUID), email(UUID) }
    @FocusState private var editing: Field?
    private let labels = [CNLabelPhoneNumberMobile,CNLabelHome,CNLabelWork,CNLabelPhoneNumberMain,CNLabelPhoneNumberiPhone,CNLabelOther]
    init(value: EditableContact, completed: @escaping () -> Void) {
        self.value = value; self.completed = completed
        _draft = State(initialValue: ContactEditDraft(contact: value.contact))
    }
    var body: some View {
        NavigationStack {
            NativeSettingsPage(title: value.existing ? "编辑联系人" : "新建联系人") {
                Section {
                    TextField("姓氏", text: $draft.familyName).textContentType(.familyName).focused($editing, equals: .family)
                    TextField("名字", text: $draft.givenName).textContentType(.givenName).focused($editing, equals: .given)
                    TextField("中间名", text: $draft.middleName).textContentType(.middleName).focused($editing, equals: .middle)
                    TextField("昵称", text: $draft.nickname).textContentType(.nickname).focused($editing, equals: .nickname)
                }
                Section {
                    TextField("公司", text: $draft.organization).textContentType(.organizationName).focused($editing, equals: .company)
                    TextField("职位", text: $draft.jobTitle).textContentType(.jobTitle).focused($editing, equals: .job)
                }
                Section("电话") {
                    ForEach($draft.phones) { $phone in
                        HStack {
                            Picker("号码标签", selection: $phone.label) {
                                ForEach(labels.contains(phone.label) ? labels : labels + [phone.label], id: \.self) { label in
                                    Text(CNLabeledValue<NSString>.localizedString(forLabel: label)).tag(label)
                                }
                            }.labelsHidden().frame(maxWidth: 105)
                            TextField("电话号码", text: $phone.value).keyboardType(.phonePad).textContentType(.telephoneNumber)
                                .focused($editing, equals: .phone(phone.id))
                        }
                    }.onDelete { draft.phones.remove(atOffsets: $0) }
                    Button("添加电话", systemImage: "plus.circle.fill") { draft.phones.append(.init(label: CNLabelPhoneNumberMobile, value: "")) }
                }
                Section("电子邮件") {
                    ForEach($draft.emails) { $email in
                        TextField("电子邮件", text: $email.value).keyboardType(.emailAddress)
                            .focused($editing, equals: .email(email.id))
                            .textContentType(.emailAddress).textInputAutocapitalization(.never)
                    }.onDelete { draft.emails.remove(atOffsets: $0) }
                    Button("添加电子邮件", systemImage: "plus.circle.fill") { draft.emails.append(.init(label: CNLabelOther, value: "")) }
                }
                if saving { Section { ProgressView("正在保存联系人") } }
            }.autocorrectionDisabled().disabled(saving)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if editing != nil { HStack { Spacer(); Button("收起键盘") { editing = nil } }.padding(.horizontal, 20).frame(minHeight: 44).background(.bar) }
                }
                .navigationTitle(value.existing ? "编辑联系人" : "新建联系人").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { completed() }.disabled(saving) }
                    ToolbarItem(placement: .confirmationAction) { Button("完成", action: save).disabled(saving || (!value.existing && !draft.hasContent)) }
                }
                .alert("无法保存联系人", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                    Button("好", role: .cancel) { error = nil }
                } message: { Text(error ?? "") }
        }.interactiveDismissDisabled(saving)
    }
    private func save() {
        saving = true
        let contact = draft.applying(to: value.contact).copy() as! CNContact
        Task {
            defer { saving = false }
            do { try await ContactEditorLoader().save(.init(contact: contact), existing: value.existing); completed() }
            catch { self.error = "联系人未能保存，请检查通讯录访问权限后重试。" }
        }
    }
}
private struct NativeExistingContactPicker: View {
    @Environment(\.palette) private var p
    @Bindable var store: CloudStore
    let selected: (String?) -> Void
    @State private var query = ""
    private var contacts: [LocalContact] {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? store.contacts : store.contacts.filter {
            $0.name.localizedCaseInsensitiveContains(key) || $0.numbers.contains { $0.contains(key) }
        }
    }
    var body: some View {
        NavigationStack {
            List {
                if contacts.isEmpty { ContentUnavailableView(query.isEmpty ? "没有可用联系人" : "没有匹配的联系人", systemImage: "person.crop.circle").listRowBackground(Color.clear) }
                ForEach(contacts) { contact in
                    Button { selected(contact.id) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(contact.name).foregroundStyle(.primary)
                            if let phone = contact.numbers.first { Text(phone).font(.subheadline).foregroundStyle(.secondary) }
                        }
                    }
                }.listRowBackground(p.card.opacity(0.82))
            }.scrollContentBackground(.hidden).background { ClearGlassBackdrop() }
                .navigationTitle("选择联系人").navigationBarTitleDisplayMode(.inline)
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索姓名或号码")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { selected(nil) } } }
                .task { if !store.previewMode { await store.loadContacts() } }
        }
    }
}
