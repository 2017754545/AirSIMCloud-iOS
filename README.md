# AirSIM Cloud iOS

Independent iOS build source for Codemagic. Requires iOS 18 or later. App bundle ID: `com.starryxhs.airsim`; Widget bundle ID: `com.starryxhs.airsim.widgets`.

The source includes the App, Widget/Live Activity, Swift packages, native tests and existing brand icon. It has no backend, Android or gateway sources, private Git history, credentials, provisioning profiles or signing identities. `SOURCE.json` records the exported source revision and file digests.

In Codemagic, use workflow `ios-v2-build`. The default `AIRSIM_VALIDATION_SCOPE=navigation` runs all App unit tests plus registered Widget URL, desktop preview and secondary navigation checks. `focused` adds login and Widget six-theme content screenshots and large text; `all` runs the full available UI matrix. Other scopes are `unit`, `boundary` and `route`.

Artifacts named `BUILD-ONLY-unsigned.ipa` cannot be installed. Signing remains a separate local step requiring valid profiles for both the App and extension. SDK compilation, simulator content screenshots and synthetic request tests do not establish real-device calls, SMS, push, Widget presentation or stereo recording acceptance. Test requests are intercepted; UI previews do not submit carrier commands.

See [ATTRIBUTIONS.md](ATTRIBUTIONS.md) for UI design attribution.

