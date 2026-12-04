import Contacts
import Foundation

enum PhoneContactLookup {
    // A VoIP push must be reported immediately. This lookup only enriches an
    // already reported call and never presents a Contacts permission prompt.
    static func name(for number: String) async -> String? {
        await Task.detached(priority: .userInitiated) { () -> String? in
            let permission = CNContactStore.authorizationStatus(for: .contacts)
            guard permission == .authorized || permission == .limited else { return nil }
            let keys = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName)]
            let predicate = CNContactStore.predicateForContacts(matching: CNPhoneNumber(stringValue: number))
            guard let contacts = try? CNContactStore().unifiedContacts(matching: predicate, keysToFetch: keys) else { return nil }
            return contacts.compactMap { CNContactFormatter.string(from: $0, style: .fullName) }
                .first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }.value
    }
}
