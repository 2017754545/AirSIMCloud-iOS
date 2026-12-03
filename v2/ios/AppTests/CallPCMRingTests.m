#import <XCTest/XCTest.h>
#include "../App/Platform/CallPCMRing.h"

@interface CallPCMRingTests : XCTestCase
@end

@implementation CallPCMRingTests
- (void)testOutputConsumesNetworkPCMOnIrregularHardwareSlices {
    CallPCMRing ring = {0};
    int16_t frame[160], rendered[257];
    uint32_t inserted = 0, consumed = 0;
    for (int packet = 0; packet < 1086; ++packet) {
        for (int i = 0; i < 160; ++i) frame[i] = (int16_t)(inserted + i);
        XCTAssertTrue(CallPCMPut(&ring, frame, 160));
        inserted += 160;
        while (CallPCMReady(&ring) >= 257) {
            XCTAssertEqual(CallPCMRender(&ring, rendered, 257), 257u);
            for (int i = 0; i < 257; ++i) XCTAssertEqual(rendered[i], (int16_t)(consumed + i));
            consumed += 257;
        }
    }
    uint32_t tail = CallPCMRender(&ring, rendered, 257);
    XCTAssertEqual(consumed + tail, inserted);
    for (uint32_t i = tail; i < 257; ++i) XCTAssertEqual(rendered[i], 0);
    XCTAssertEqual(CallPCMRender(&ring, rendered, 257), 0u);
}

- (void)testPlayoutPrimesThreeFramesAndRebuffersAfterStarvation {
    CallPCMRing ring = {0}; bool primed = false;
    int16_t frame[160], output[160];
    for (int i = 0; i < 160; i++) frame[i] = 1234;
    for (int packet = 0; packet < 2; packet++) {
        XCTAssertTrue(CallPCMPut(&ring, frame, 160));
        XCTAssertEqual(CallPCMRenderBuffered(&ring, output, 160, &primed), 0u);
        XCTAssertFalse(primed); XCTAssertEqual(output[0], 0);
    }
    XCTAssertEqual(CallPCMReady(&ring), 320u);
    XCTAssertTrue(CallPCMPut(&ring, frame, 160));
    for (int packet = 0; packet < 3; packet++) {
        XCTAssertEqual(CallPCMRenderBuffered(&ring, output, 160, &primed), 160u);
        XCTAssertTrue(primed); XCTAssertEqual(output[0], 1234); XCTAssertEqual(output[159], 1234);
    }
    XCTAssertEqual(CallPCMRenderBuffered(&ring, output, 160, &primed), 0u); XCTAssertFalse(primed);
    XCTAssertTrue(CallPCMPut(&ring, frame, 160));
    XCTAssertEqual(CallPCMRenderBuffered(&ring, output, 160, &primed), 0u);
    XCTAssertEqual(CallPCMReady(&ring), 160u);
}

- (void)testMicrophoneRingPreservesPartialFramesAndRejectsOverflow {
    CallPCMRing ring = {0};
    atomic_store(&ring.written, UINT32_MAX - 100u);
    atomic_store(&ring.read, UINT32_MAX - 100u);
    int16_t input[CallPCMCapacity], read[CallPCMFrame];
    for (int i = 0; i < CallPCMCapacity; ++i) input[i] = (int16_t)(i - 7);
    XCTAssertTrue(CallPCMPut(&ring, input, 117));
    XCTAssertLessThan(CallPCMReady(&ring), (uint32_t)CallPCMFrame);
    XCTAssertTrue(CallPCMPut(&ring, input + 117, CallPCMCapacity - 117));
    XCTAssertFalse(CallPCMPut(&ring, input, 1));
    XCTAssertEqual(CallPCMGet(&ring, read, CallPCMFrame), (uint32_t)CallPCMFrame);
    XCTAssertEqual(memcmp(input, read, sizeof(read)), 0);
    XCTAssertTrue(CallPCMPut(&ring, input, CallPCMFrame));
}
@end
