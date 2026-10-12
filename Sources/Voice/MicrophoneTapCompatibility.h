#import <AVFAudio/AVFAudio.h>

NS_ASSUME_NONNULL_BEGIN

/// Narrow exception boundary for the pre-macOS 27 tap API.
@interface MicrophoneTapCompatibility : NSObject
+ (BOOL)installOnNode:(AVAudioNode *)node
               format:(AVAudioFormat *)format
                block:(AVAudioNodeTapBlock)block
                error:(NSError * _Nullable * _Nullable)error
    NS_SWIFT_NAME(install(on:format:block:));
@end

NS_ASSUME_NONNULL_END
