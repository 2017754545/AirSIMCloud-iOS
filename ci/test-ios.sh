#!/usr/bin/env bash
set -euo pipefail
export VOXORA_SIMULATOR_MODEL="${VOXORA_SIMULATOR_MODEL:-iPhone 16 Pro Max}"
case "${APP_PRODUCT:-Voxora}" in
  Voxora) APP_BUNDLE_ID=com.voxora.ios ;;
  *) echo 'Unexpected simulator application identity'; exit 1 ;;
esac
DEVICE_ID=$(python3 ci/ensure-simulator.py)
TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests -only-testing:VoxoraCloudV2UITests)
case "${VOXORA_VALIDATION_SCOPE:-navigation}" in
  all) ;;
  navigation)
    TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSecondaryAndTertiaryNavigationKeepsBackControls) ;;
  focused)
    TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testLoginAcrossAppearanceModes
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testStandardTypographyKeepsCallControlsReachable
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSecondaryAndTertiaryNavigationKeepsBackControls) ;;
  phone|states)
    TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testEmptyStatesAndErrorAcrossAppearanceModes
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSMSConfirmationKeepsDraftWhenCancelledAcrossAppearanceModes
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSMSFullBodySheetReturnsToThreadAcrossAppearanceModes
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testEmptySMSAndContactSearchShowOneMatchingState
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testAccountMenusAcrossAppearanceModes
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testConversationKeepsHistoryPositionAndFollowsLatest
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testGatewayDetailReflectsSnapshotChanges
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSecondaryAndTertiaryNavigationKeepsBackControls
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSMSSearchOpensOlderMatchAndPreservesQueryAcrossAppearanceModes) ;;
  keyboard)
    TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSMSConfirmationKeepsDraftWhenCancelledAcrossAppearanceModes
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testEmptySMSAndContactSearchShowOneMatchingState
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSecondaryAndTertiaryNavigationKeepsBackControls) ;;
  search)
    TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSMSSearchOpensOlderMatchAndPreservesQueryAcrossAppearanceModes
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testConversationKeepsHistoryPositionAndFollowsLatest
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testEmptySMSAndContactSearchShowOneMatchingState
      -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSMSFullBodySheetReturnsToThreadAcrossAppearanceModes) ;;
  permissions) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests -only-testing:VoxoraCloudV2UITests/LaunchPermissionsTests) ;;
  appearance) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testGatewayBatteryStatesRemainTruthfulAcrossPalettes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testLoginAcrossAppearanceModes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testAppearancePickerOffersOnlyTwoPalettesAndSystem
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testPrimaryPagesAcrossAppearanceModes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testProMaxLayoutsKeepControlsInsideSafeArea
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSMSFullBodySheetReturnsToThreadAcrossAppearanceModes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testConversationKeepsHistoryPositionAndFollowsLatest
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testCallMetadataRemainsReadableAcrossPalettes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testVoicemailAndNativeContactFormsAcrossPalettes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSecondaryAndTertiaryNavigationKeepsBackControls) ;;
  switches) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testAppearancePickerOffersOnlyTwoPalettesAndSystem
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testLoginAcrossAppearanceModes) ;;
  native) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testAppearancePickerOffersOnlyTwoPalettesAndSystem
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testPrimaryPagesAcrossAppearanceModes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testProMaxLayoutsKeepControlsInsideSafeArea
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testDialWithoutDefaultChoosesBeforePreparingCall
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testDTMFShowsEnteredDigitsAndRetainsThemWhenReopened
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testNativeContactsNavigateToDialConfirmation
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testMyTabKeepsPreviousSecondaryAndTertiaryMenus
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testCallAndSecondaryPagesAcrossAppearanceModes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testNativeLineMenuAndContactMessageKeepVoxoraRouting
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSMSFullBodySheetReturnsToThreadAcrossAppearanceModes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testConversationKeepsHistoryPositionAndFollowsLatest
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testLoginAcrossAppearanceModes) ;;
  audio) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testAudioToolsAcrossSupportedPalettes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testDTMFShowsEnteredDigitsAndRetainsThemWhenReopened
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testProMaxLayoutsKeepControlsInsideSafeArea
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testMyTabKeepsPreviousSecondaryAndTertiaryMenus) ;;
  audit) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testAppearancePickerOffersOnlyTwoPalettesAndSystem
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testPrimaryPagesAcrossAppearanceModes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testCallAndSecondaryPagesAcrossAppearanceModes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testProMaxLayoutsKeepControlsInsideSafeArea
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSMSSearchOpensOlderMatchAndPreservesQueryAcrossAppearanceModes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testConversationKeepsHistoryPositionAndFollowsLatest
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSMSFullBodySheetReturnsToThreadAcrossAppearanceModes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testNativeMessagesUseContactEntryAndKeepDraft
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testUnverifiedPrefixLocationIsNotInventedInPhoneContactAndSMS
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testNativeContactCardsAndCallHistoryAcrossPalettes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testNativeContactsNavigateToDialConfirmation
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testNativeLineMenuAndContactMessageKeepVoxoraRouting
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testMyTabKeepsPreviousSecondaryAndTertiaryMenus
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testVoicemailAndNativeContactFormsAcrossPalettes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testDTMFShowsEnteredDigitsAndRetainsThemWhenReopened) ;;
  voicemail) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testVOXORACallControlsAndNativeInterpretation
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testStandardTypographyKeepsCallControlsReachable
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testVoicemailAndNativeContactFormsAcrossPalettes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testNativeContactCardsAndCallHistoryAcrossPalettes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSMSSearchOpensOlderMatchAndPreservesQueryAcrossAppearanceModes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testConversationKeepsHistoryPositionAndFollowsLatest
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testNativeMessagesUseContactEntryAndKeepDraft
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSMSFullBodySheetReturnsToThreadAcrossAppearanceModes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testMyTabKeepsPreviousSecondaryAndTertiaryMenus
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testProMaxLayoutsKeepControlsInsideSafeArea
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testAppearancePickerOffersOnlyTwoPalettesAndSystem
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testNativeContactsNavigateToDialConfirmation
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testDTMFShowsEnteredDigitsAndRetainsThemWhenReopened) ;;
  contacts) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testVOXORACallControlsAndNativeInterpretation
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testVoicemailAndNativeContactFormsAcrossPalettes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testNativeContactCardsAndCallHistoryAcrossPalettes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testNativeContactsNavigateToDialConfirmation) ;;
  call-feedback) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testSMSSearchOpensOlderMatchAndPreservesQueryAcrossAppearanceModes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testConversationKeepsHistoryPositionAndFollowsLatest
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testInterpretationConversationAndRealProcessingStatesFitCompactGlassPages
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testInterpretationTypingPreviewAndSettingsHaveSeparateReachableControls
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testNotificationDestinationsOpenMessageCallAndVoicemailDetails
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testDialShowsPreparationWithoutWaitingForGateway
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testDialWithoutDefaultChoosesBeforePreparingCall
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testVOXORACallControlsAndNativeInterpretation
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testDTMFShowsEnteredDigitsAndRetainsThemWhenReopened
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testCallMetadataRemainsReadableAcrossPalettes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testStandardTypographyKeepsCallControlsReachable
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testProMaxLayoutsKeepControlsInsideSafeArea) ;;
  security) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests) ;;
  security-login) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests -only-testing:VoxoraCloudV2UITests) ;;
  gateway) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testGatewayJoinShowsPendingAndRejectsMalformedCode
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testGatewayDetailReflectsSnapshotChanges
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testAccountMenusAcrossAppearanceModes) ;;
  history-swipe) TEST_SELECTION=(-only-testing:VoxoraCloudV2UITests/HistoryDeletionUITests/testCallHistorySwipeDelete) ;;
  history) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests
    -only-testing:VoxoraCloudV2UITests/HistoryDeletionUITests
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testVoicemailAndNativeContactFormsAcrossPalettes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testGatewayDetailReflectsSnapshotChanges
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testNotificationDestinationsOpenMessageCallAndVoicemailDetails) ;;
  unit) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests) ;;
  boundary) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests/SessionBoundaryTests) ;;
  route) TEST_SELECTION=(-only-testing:VoxoraCloudV2Tests/RouteBindingTests -only-testing:VoxoraCloudV2Tests/CloudContractTests) ;;
  *) echo 'Unknown validation scope'; exit 2 ;;
esac
if [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "phone" ]; then
  TEST_SELECTION+=(-only-testing:VoxoraCloudV2UITests/LaunchPermissionsTests -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testConnectionCheckAlwaysShowsItsResult -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testDialShowsPreparationWithoutWaitingForGateway
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testProMaxLayoutsKeepControlsInsideSafeArea
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testLoginAcrossAppearanceModes
    -only-testing:VoxoraCloudV2UITests/ThemeSmokeTests/testStandardTypographyKeepsCallControlsReachable)
fi
mkdir -p build
# Retained native stacks show UIKit system media stalling in AVPlayer/CoreAudio on the CI simulator.
# This changes only the disposable simulator preference; app media paths and test assertions remain intact.
python3 ci/boot-simulator.py "$DEVICE_ID"
xcrun simctl spawn "$DEVICE_ID" defaults write com.apple.preferences.sounds keyboard -bool false
xcrun simctl spawn "$DEVICE_ID" defaults read com.apple.preferences.sounds keyboard | tee build/keyboard-click-preference.txt
# Suppress the OS QuickPath onboarding movie in the disposable simulator.
# References: expo/eas-cli#3153 and Chromium ios/build/bots/scripts/iossim_util.py.
xcrun simctl spawn "$DEVICE_ID" defaults write com.apple.keyboard.ContinuousPath KeyboardContinuousPathEnabled -bool false
for KEYBOARD_TUTORIAL in DidShowContinuousPathIntroduction KeyboardDidShowProductivityTutorial DidShowGestureKeyboardIntroduction UIKeyboardDidShowInternationalInfoIntroduction; do
  xcrun simctl spawn "$DEVICE_ID" defaults write com.apple.keyboard.preferences "$KEYBOARD_TUTORIAL" -bool true
done
xcrun simctl spawn "$DEVICE_ID" defaults read com.apple.keyboard.ContinuousPath KeyboardContinuousPathEnabled > build/keyboard-continuous-path-preference.txt
xcrun simctl spawn "$DEVICE_ID" defaults read com.apple.keyboard.preferences DidShowContinuousPathIntroduction > build/keyboard-tutorial-preference.txt
system_profiler SPAudioDataType > build/host-audio-devices.txt
if [ "${VOXORA_SIMULATOR_PREFLIGHT_ONLY:-0}" = "1" ]; then exit 0; fi
python3 - <<'PY'
import json,os
from pathlib import Path
source=json.loads(Path('SOURCE.json').read_text())
simulator=json.loads(Path('build/simulator-identity.json').read_text())
Path('build/build-info.json').write_text(json.dumps({'public_commit':os.environ.get('CM_COMMIT'),
    'source_revision':source['source_revision'],'build':source['build'],
    'validation_scope':os.environ.get('VOXORA_VALIDATION_SCOPE','navigation'),
    'simulator_model':os.environ['VOXORA_SIMULATOR_MODEL'],'simulator_os':simulator['os_version'],
    'signed':False,'real_device_acceptance':False},indent=2))
PY
if [ "${VOXORA_AUDIT_BASELINE:-0}" = "1" ]; then
  python3 ci/verify-ios-audit-baseline.py "$DEVICE_ID"
fi
if [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "contacts" ] || [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "history" ] || [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "gateway" ]; then
  # Only the disposable simulator receives this grant. The app requests real
  # user authorization before presenting a system contact editor on an iPhone.
  CONTACT_BUNDLE="$APP_BUNDLE_ID"
  xcrun simctl privacy "$DEVICE_ID" grant contacts "$CONTACT_BUNDLE"
fi
python3 ci/sample-native-hangs.py "$DEVICE_ID" &
SAMPLE_PID=$!
trap 'kill "$SAMPLE_PID" 2>/dev/null || true' EXIT
set +e
UNIT_RESULT=0
TEST_ACTION=test
if [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "history-swipe" ]; then
  # Warm the app outside XCTest before attaching its first accessibility session.
  # iOS 27's cold Xcode launch can time out before the test reaches its first query.
  set -e
  xcodebuild -project v2/ios/VoxoraCloudV2.xcodeproj -scheme VoxoraCloudV2 \
    -destination "platform=iOS Simulator,id=$DEVICE_ID" -derivedDataPath build/ios-simulator \
    CODE_SIGN_IDENTITY=- build-for-testing 2>&1 | tee ios-prewarm-build.log
  xcrun simctl install "$DEVICE_ID" build/ios-simulator/Build/Products/Debug-iphonesimulator/Voxora.app
  SIMCTL_CHILD_VOXORA_UI_CAPTURE=home xcrun simctl launch --terminate-running-process "$DEVICE_ID" "$APP_BUNDLE_ID"
  sleep 5
  xcrun simctl io "$DEVICE_ID" screenshot build/swipe-prewarm.png
  TEST_ACTION=test-without-building
  set +e
fi
if [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "call-feedback" ] || [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "history" ] || [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "gateway" ] || [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "security-login" ] || [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "appearance" ]; then
  xcodebuild -project v2/ios/VoxoraCloudV2.xcodeproj -scheme VoxoraCloudV2 \
    -parallel-testing-enabled NO \
    -destination "platform=iOS Simulator,id=$DEVICE_ID" -derivedDataPath build/ios-simulator \
    -resultBundlePath build/Unit.xcresult -only-testing:VoxoraCloudV2Tests CODE_SIGN_IDENTITY=- test 2>&1 | tee ios-unit.log
  UNIT_RESULT=${PIPESTATUS[0]}
  set -e
  xcrun xcresulttool get test-results summary --path build/Unit.xcresult > build/unit-tests-summary.json
  kill "$SAMPLE_PID" 2>/dev/null || true
  wait "$SAMPLE_PID" 2>/dev/null || true
  # The unit-test host uses real system CallKit/Siri frameworks. Release its
  # simulator process and assertions before starting the separate UI-test host.
  SIMULATOR_APP="build/ios-simulator/Build/Products/Debug-iphonesimulator/${APP_PRODUCT:-Voxora}.app"
  SIMULATOR_BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$SIMULATOR_APP/Info.plist")
  if [ "$SIMULATOR_BUNDLE_ID" != "$APP_BUNDLE_ID" ]; then echo 'Unexpected simulator application identity'; exit 1; fi
  xcrun simctl terminate "$DEVICE_ID" "$SIMULATOR_BUNDLE_ID" 2>/dev/null || true
  xcrun simctl shutdown "$DEVICE_ID"
  python3 ci/boot-simulator.py "$DEVICE_ID"
  if [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "security-login" ] || [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "appearance" ]; then
    # Both UI scopes open Contacts editors and cancel without saving.
    # Seed prior consent only in this disposable simulator, after installation;
    # the separate first-launch test still resets microphone authorization.
    xcrun simctl privacy "$DEVICE_ID" grant contacts "$SIMULATOR_BUNDLE_ID"
    # Warm the selected app after the unit-host restart. This uses only the
    # Debug memory-only fixture; all login assertions still run in XCTest.
    SIMCTL_CHILD_VOXORA_UI_CAPTURE=home xcrun simctl launch --terminate-running-process "$DEVICE_ID" "$SIMULATOR_BUNDLE_ID"
    sleep 5
    xcrun simctl io "$DEVICE_ID" screenshot build/login-prewarm.png
    xcrun simctl terminate "$DEVICE_ID" "$SIMULATOR_BUNDLE_ID"
  fi
  python3 ci/sample-native-hangs.py "$DEVICE_ID" &
  SAMPLE_PID=$!
  UI_SELECTION=()
  for selection in "${TEST_SELECTION[@]}"; do
    if [ "$selection" != '-only-testing:VoxoraCloudV2Tests' ]; then UI_SELECTION+=("$selection"); fi
  done
  TEST_SELECTION=("${UI_SELECTION[@]}")
  set +e
fi
xcodebuild -project v2/ios/VoxoraCloudV2.xcodeproj -scheme VoxoraCloudV2 \
  -parallel-testing-enabled NO \
  -destination "platform=iOS Simulator,id=$DEVICE_ID" -derivedDataPath build/ios-simulator \
  -resultBundlePath build/ThemeSmoke.xcresult "${TEST_SELECTION[@]}" CODE_SIGN_IDENTITY=- "$TEST_ACTION" 2>&1 | tee ios-simulator.log
RESULT=${PIPESTATUS[0]}
kill "$SAMPLE_PID" 2>/dev/null || true
wait "$SAMPLE_PID" 2>/dev/null || true
trap - EXIT
set -e
if [ -d build/ThemeSmoke.xcresult ]; then
  xcrun xcresulttool export attachments --path build/ThemeSmoke.xcresult --output-path build/screenshots || echo 'Screenshot export failed; original xcresult is retained'
  xcrun xcresulttool export diagnostics --path build/ThemeSmoke.xcresult --output-path build/test-diagnostics || echo 'Native diagnostics remain in xcresult'
  xcrun xcresulttool get test-results summary --path build/ThemeSmoke.xcresult > build/tests-summary.json || true
fi
if [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "call-feedback" ] || [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "history" ] || [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "gateway" ] || [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "security-login" ] || [ "${VOXORA_VALIDATION_SCOPE:-navigation}" = "appearance" ]; then
  cp build/tests-summary.json build/ui-tests-summary.json
  python3 ci/merge-ios-test-summaries.py build/unit-tests-summary.json build/ui-tests-summary.json build/tests-summary.json
  if [ "$UNIT_RESULT" -ne 0 ]; then RESULT=$UNIT_RESULT; fi
fi
exit "$RESULT"
