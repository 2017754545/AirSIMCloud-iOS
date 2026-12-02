# AirSIM Cloud iOS

AirSIM Cloud runs on iOS 18 and later. Build 200111 contains the iPhone app with bundle ID `com.starryxhs.airsim`. System calls use CallKit.

Codemagic workflow `ios-v2-build` compiles Release for iPhone. `AIRSIM_VALIDATION_SCOPE=navigation` runs the client unit tests, secondary navigation. Choose `focused` to include login themes and large text or `all` for the complete simulator UI suite. Use `states` for six-theme empty, conversation, account-menu and live-state regressions, or `keyboard` for the focused input/cancel regressions. Use `search` for older-message matching, search-return context and conversation anchor regressions. Additional unit test selections are `unit`, `boundary` and `route`.

The build publishes an unsigned IPA for local signing. `SOURCE.json` records the source commit and file digests. Simulator tests use fixture accounts and intercepted requests. Carrier audio, stereo recording playback and push delivery require verification on an installed device.

Design attribution is in [ATTRIBUTIONS.md](ATTRIBUTIONS.md).

Native diagnostic artifacts retain failed results and automatic process samples. A successful compilation alone does not establish device acceptance.
