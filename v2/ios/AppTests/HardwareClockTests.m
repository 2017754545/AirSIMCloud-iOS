#import <XCTest/XCTest.h>
#import <AVFAudio/AVFAudio.h>
#import "../App/Platform/CallHardwareIO.h"

@interface HardwareClockTests : XCTestCase
@end
@implementation HardwareClockTests
- (void)testEarlyThenDuplexWithSystemCallbacks {
    AVAudioSession *session = AVAudioSession.sharedInstance;
    NSError *error = nil;
    XCTAssertEqual(session.recordPermission, AVAudioSessionRecordPermissionGranted);
    XCTAssertTrue([session setCategory:AVAudioSessionCategoryPlayAndRecord mode:AVAudioSessionModeVoiceChat options:0 error:&error], @"%@", error);
    XCTAssertTrue([session setActive:YES error:&error], @"%@", error);
    int16_t frame[160], mic[160];
    for (int i = 0; i < 160; ++i) frame[i] = i % 2 ? 2800 : -2800;
    for (int stage = 0; stage < 3; ++stage) {
        bool capture = stage != 0;
        CallHardwareIO *io = NULL;
        int32_t status = CallIOStart(capture, stage == 1, &io);
        XCTAssertEqual(status, 0, @"stage %d startup", stage);
        if (!io) continue;
        int playedPeak = 0;
        unsigned micFrames = 0;
        for (int tick = 0; tick < 160; ++tick) {
            CallIOEnqueue(io, frame);
            [NSThread sleepForTimeInterval:0.02];
            while (CallIOReadMicrophone(io, mic)) ++micFrames;
            int peak = CallIOTakeOutputPeak(io);
            if (peak > playedPeak) playedPeak = peak;
            if (CallIORenderedSamples(io) >= 4800 && (!capture || micFrames >= 30)) break;
        }
        uint32_t rendered = CallIORenderedSamples(io), captured = CallIOCapturedSamples(io);
        NSLog(@"AIRSIM_AUDIO_CHECK stage=%d renderedSamples=%u outputPeak=%d capturedSamples=%u completeMicFrames=%u inputError=%d", stage, rendered, playedPeak, captured, micFrames, CallIOLastInputError(io));
        XCTAssertGreaterThanOrEqual(rendered, 4800u);
        XCTAssertEqual(playedPeak, 2800);
        if (capture) { XCTAssertGreaterThanOrEqual(micFrames, 30u); XCTAssertGreaterThanOrEqual(captured, 4800u); }
        else { XCTAssertEqual(micFrames, 0u); XCTAssertEqual(captured, 0u); }
        CallIOStop(io);
    }
    [session setActive:NO error:nil];
}
@end

