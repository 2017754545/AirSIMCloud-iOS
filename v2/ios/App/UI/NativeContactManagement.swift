import SwiftUI
@preconcurrency import Contacts
@preconcurrency import ContactsUI
import CoreTransferable
import UniformTypeIdentifiers

// System contact forms perform the actual save, with the user's Done/Cancel controls.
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
            } catch { self.error = "请在系统设置中允许 VOXORA 访问联系人，再新建联系人。" }
        }
    }
    func open(_ identifier: String, adding number: String?) {
        loading = true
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
        }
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
        }.disabled(actions.loading)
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
            NativeExistingContactPicker { id in actions.pickedIdentifier = id; actions.picking = false }
        }
        .alert("无法打开联系人", isPresented: Binding(get: { actions.error != nil }, set: { if !$0 { actions.error = nil } })) {
            Button("好", role: .cancel) { actions.error = nil }
        } message: { Text(actions.error ?? "") }
    }
}
private struct NativeContactEditor: UIViewControllerRepresentable {
    let value: EditableContact
    let completed: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completed: completed) }
    func makeUIViewController(context: Context) -> UINavigationController {
        let editor = value.existing ? CNContactViewController(for: value.contact) : CNContactViewController(forNewContact: value.contact)
        editor.contactStore = CNContactStore(); editor.delegate = context.coordinator
        editor.allowsActions = false; editor.allowsEditing = true
        let navigation = UINavigationController(rootViewController: editor)
        if value.existing { editor.setEditing(true, animated: false) }
        return navigation
    }
    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
    @MainActor final class Coordinator: NSObject, @preconcurrency CNContactViewControllerDelegate {
        let completed: () -> Void
        init(completed: @escaping () -> Void) { self.completed = completed }
        func contactViewController(_ viewController: CNContactViewController, didCompleteWith contact: CNContact?) { completed() }
    }
}
private struct NativeExistingContactPicker: UIViewControllerRepresentable {
    let selected: (String?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(selected: selected) }
    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let picker = CNContactPickerViewController(); picker.delegate = context.coordinator
        picker.predicateForSelectionOfContact = NSPredicate(value: true)
        return picker
    }
    func updateUIViewController(_ controller: CNContactPickerViewController, context: Context) {}
    @MainActor final class Coordinator: NSObject, @preconcurrency CNContactPickerDelegate {
        let selected: (String?) -> Void
        init(selected: @escaping (String?) -> Void) { self.selected = selected }
        func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) { selected(contact.identifier) }
        func contactPickerDidCancel(_ picker: CNContactPickerViewController) { selected(nil) }
    }
}
