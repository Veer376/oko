#import <XCTest/XCTest.h>
#import "../Sources/Voice/Capture/MicrophoneTapCompatibility.h"

// Exercise the actual Objective-C boundary without accessing any microphone.
@interface RejectedMicrophoneTapNode : AVAudioMixerNode
@end
@implementation RejectedMicrophoneTapNode
- (void)installTapOnBus:(AVAudioNodeBus)bus bufferSize:(AVAudioFrameCount)bufferSize
                format:(AVAudioFormat *)format block:(AVAudioNodeTapBlock)block {
    @throw [NSException exceptionWithName:@"FixtureFormatMismatch"
                                  reason:@"private fixture reason" userInfo:nil];
}
@end

@interface MicrophoneTapCompatibilityTests : XCTestCase
@end
@implementation MicrophoneTapCompatibilityTests
- (void)testLegacyTapExceptionBecomesErrorWithoutLeakingNativeReason {
    NSError *error = nil;
    BOOL installed = [MicrophoneTapCompatibility installOnNode:[RejectedMicrophoneTapNode new]
        format:[[AVAudioFormat alloc] initStandardFormatWithSampleRate:16000 channels:1]
        block:^(AVAudioPCMBuffer *buffer, AVAudioTime *when) {} error:&error];
    XCTAssertFalse(installed);
    XCTAssertEqualObjects(error.domain, @"Oko.MicrophoneTap");
    XCTAssertEqual(error.code, 1);
    XCTAssertFalse([error.localizedDescription containsString:@"private fixture reason"]);
}
@end
