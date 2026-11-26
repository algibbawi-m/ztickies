#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The private embedded service returns no information about the destination’s content.
@protocol ZtickiesTypingService
- (void)checkAccessWithPrompt:(BOOL)prompt reply:(void (^)(BOOL))reply
    NS_SWIFT_NAME(checkAccess(prompt:reply:));
- (void)prepareProcess:(pid_t)pid reply:(void (^)(BOOL))reply
    NS_SWIFT_NAME(prepare(process:reply:));
- (void)insertText:(NSString *)text reply:(void (^)(BOOL))reply
    NS_SWIFT_NAME(insert(_:reply:));
@end

NS_ASSUME_NONNULL_END
