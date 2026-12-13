# Permissions

2026-12-14 · Hank ZHONG

## iPhone: microphone and notifications

Microphone sends your voice to an authorized active call, not continuous ambient surveillance. Refusing it prevents normal outgoing call audio. Setup may request it at first launch; status is available in system-permission settings or checked when calling.

Notifications, sounds, badges and call wakeups support call/SMS alerts. Refusal may suppress background alerts or delay answering. OS-managed VoIP/background audio is not unlimited background-recording permission.

## iPhone: contacts, speech and photos

Contacts support local matching, selection and changes you confirm. Refusal still permits number-based communication; limited access only exposes permitted contacts.

Speech permission supports manually enabled voicemail transcription and interpretation. Refusal does not disable ordinary calls or voicemail playback. Recognition requires on-device resources and stops when unavailable.

Camera access scans the Android gateway pairing QR or captures a contact picture through system editing. Refusal prevents new QR pairing without disabling an already paired gateway. Photos are only for choosing contact pictures. Camera frames stay local and are not uploaded. No location, advertising-tracking, Bluetooth or local-network discovery permissions are requested.

## iPhone: system capabilities and extensions

The default-calling-app role is selected by you on supported systems; it is not taken automatically. CallKit supplies system call UI.

Widgets and notification extensions use same-group storage/shared Keychain for scoped status and current-account preview keys, not arbitrary key access by other apps. Associated-domain, Siri or App Attest entitlements alone do not mean a new feature or data collection is active.

## Android: phone, lines and call history

CALL_PHONE / ANSWER_PHONE_CALLS execute authorized SIM call operations; refusal disables the corresponding remote control. The default-phone role requires OS confirmation.

READ_PHONE_STATE / READ_PHONE_NUMBERS read SIM/carrier, call state and the number the OS can provide. Refusal may leave line status or numbers unavailable.

READ_CALL_LOG / WRITE_CALL_LOG display/manage device call history subject to OS/default-phone restrictions. Refusal is not a condition of cloud-account authority.

## Android: SMS and audio

READ_SMS / RECEIVE_SMS / SEND_SMS support local history, incoming SMS broadcasts and sending on your selected SIM. Refusal disables the corresponding flow; these grants do not authorize bulk spam, cross-tenant access or bypassing OS confirmation.

RECORD_AUDIO and a separately authorized Shizuku audio service support the call bridge and voicemail. Without authorization or a working bridge, call status may remain available while two-way audio is unavailable. Voxora does not grant itself Shizuku authority.

## Android: background operation and updates

Notifications/full-screen calls support foreground-service status and answering UI; full-screen display may require a separate OS grant. Foreground service types cover phone/microphone/remote messaging, boot permission resumes an authorized gateway, and Internet supports encrypted connectivity.

REQUEST_INSTALL_PACKAGES opens the system installer only when you choose to install a verified update; there is no silent installation or bypass of safety checks. The app does not request location, broad-storage, contacts, camera or accessibility-service access.

## Linux and revocation

Linux uses its dedicated configuration directory, process user, network access and explicitly configured local telephony/audio interfaces. There is no mobile-style runtime prompt, automatic service enabling or takeover of existing hardware.

Revoke OS permissions, disable Shizuku, stop the gateway or sign out. OS permissions, member roles, gateway approval and endpoint-public-key trust are separate controls; none substitutes for another.

[Voxora Connect](README.md) · [zhong.hx@outlook.com](mailto:zhong.hx@outlook.com)
