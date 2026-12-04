import XCTest
@preconcurrency import Contacts
@testable import AirSIMCloudV2

@MainActor final class ContactEditingTests: XCTestCase {
    func testEditingPreservesUnchangedContactFieldsAndLabeledValueIdentity() {
        let original = CNMutableContact()
        original.givenName = "原名字"; original.familyName = "张"
        original.departmentName = "研发"; original.note = "保留的原有备注"
        original.phoneNumbers = [CNLabeledValue(label: "自定义电话", value: CNPhoneNumber(stringValue: "13800000000"))]
        original.emailAddresses = [CNLabeledValue(label: CNLabelWork, value: "before@example.com" as NSString)]
        original.urlAddresses = [CNLabeledValue(label: CNLabelHome, value: "https://example.com" as NSString)]
        var draft = ContactEditDraft(contact: original)
        draft.givenName = "新名字"; draft.phones[0].value = "13900000000"; draft.emails[0].value = "after@example.com"
        let changed = draft.applying(to: original)
        XCTAssertEqual(changed.givenName, "新名字"); XCTAssertEqual(original.givenName, "原名字")
        XCTAssertEqual(changed.departmentName, original.departmentName); XCTAssertEqual(changed.note, original.note)
        XCTAssertEqual(changed.urlAddresses, original.urlAddresses)
        XCTAssertEqual(changed.phoneNumbers[0].identifier, original.phoneNumbers[0].identifier)
        XCTAssertEqual(changed.phoneNumbers[0].label, "自定义电话")
        XCTAssertEqual(changed.phoneNumbers[0].value.stringValue, "13900000000")
        XCTAssertEqual(changed.emailAddresses[0].identifier, original.emailAddresses[0].identifier)
        XCTAssertEqual(changed.emailAddresses[0].value as String, "after@example.com")
    }
    func testEmptyDraftCannotCreateAnEmptyContactAndBlankRowsAreRemoved() {
        let original = CNMutableContact(); var draft = ContactEditDraft(contact: original)
        draft.givenName = "  "; draft.phones = [.init(label: CNLabelHome, value: " ")]
        draft.emails = [.init(label: CNLabelOther, value: " ")]; XCTAssertFalse(draft.hasContent)
        draft.phones.append(.init(label: CNLabelPhoneNumberMobile, value: " +8613800000000 "))
        XCTAssertTrue(draft.hasContent)
        let changed = draft.applying(to: original)
        XCTAssertEqual(changed.phoneNumbers.count, 1); XCTAssertEqual(changed.phoneNumbers[0].value.stringValue, "+8613800000000")
        XCTAssertTrue(changed.emailAddresses.isEmpty); XCTAssertTrue(original.phoneNumbers.isEmpty)
    }
}
