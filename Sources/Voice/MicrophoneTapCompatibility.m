#import "MicrophoneTapCompatibility.h"

@implementation MicrophoneTapCompatibility
+ (BOOL)installOnNode:(AVAudioNode *)node
               format:(AVAudioFormat *)format
                block:(AVAudioNodeTapBlock)block
                error:(NSError **)error {
    @try {
        [node installTapOnBus:0 bufferSize:1024 format:format block:block];
        return YES;
    } @catch (NSException *exception) {
        // Do not propagate exception reasons containing native/device internals.
        if (error) {
            *error = [NSError errorWithDomain:@"Companion.MicrophoneTap" code:1
                userInfo:@{NSLocalizedDescriptionKey: @"The microphone route rejected audio capture."}];
        }
        return NO;
    }
}
@end
