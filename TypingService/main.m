#import "TypingServiceProtocol.h"
#import <AppKit/NSWorkspace.h>
#import <AppKit/NSRunningApplication.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>

static id copyAttribute(AXUIElementRef element, CFStringRef name) {
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue(element, name, &value) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(value);
}

static AXUIElementRef focusedElement(AXUIElementRef application) {
    id value = copyAttribute(application, kAXFocusedUIElementAttribute);
    return value && CFGetTypeID((__bridge CFTypeRef)value) == AXUIElementGetTypeID()
        ? (__bridge_retained AXUIElementRef)value : NULL;
}

static BOOL isTextField(AXUIElementRef element) {
    id role = copyAttribute(element, kAXRoleAttribute);
    if (![role isKindOfClass:NSString.class] ||
        ![@[(__bridge NSString *)kAXTextFieldRole, (__bridge NSString *)kAXTextAreaRole,
            (__bridge NSString *)kAXComboBoxRole] containsObject:role]) return NO;

    id subrole = copyAttribute(element, kAXSubroleAttribute);
    return ![subrole isEqual:(__bridge NSString *)kAXSecureTextFieldSubrole]
        && ![copyAttribute(element, kAXEnabledAttribute) isEqual:@NO];
}

static BOOL isSettable(AXUIElementRef element, CFStringRef attribute) {
    Boolean writable = false;
    return AXUIElementIsAttributeSettable(element, attribute, &writable) == kAXErrorSuccess && writable;
}

static BOOL selection(AXUIElementRef field, CFRange *range) {
    id attribute = copyAttribute(field, kAXSelectedTextRangeAttribute);
    CFTypeRef value = (__bridge CFTypeRef)attribute;
    return value && CFGetTypeID(value) == AXValueGetTypeID()
        && AXValueGetValue(value, kAXValueTypeCFRange, range)
        && range->location >= 0 && range->length >= 0;
}

static BOOL stillFocused(AXUIElementRef app, AXUIElementRef field, pid_t pid) {
    AXUIElementRef current = focusedElement(app);
    BOOL matches = current && CFEqual(current, field) && !IsSecureEventInputEnabled()
        && NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == pid;
    if (current) CFRelease(current);
    return matches;
}

static BOOL typeUnicode(NSString *text, AXUIElementRef app, AXUIElementRef field, pid_t pid) {
    CFRange before;
    if (!isSettable(field, kAXValueAttribute) || !selection(field, &before) || !CGPreflightPostEventAccess()) return NO;

    // Send text as one event so line breaks are text, with no Return key or clipboard operation.
    NSMutableData *buffer = [NSMutableData dataWithLength:text.length * sizeof(UniChar)];
    [text getCharacters:buffer.mutableBytes range:NSMakeRange(0, text.length)];
    CGEventRef down = CGEventCreateKeyboardEvent(NULL, kVK_ANSI_A, true);
    CGEventRef up = CGEventCreateKeyboardEvent(NULL, kVK_ANSI_A, false);
    BOOL sent = NO;
    if (down && up) {
        CGEventKeyboardSetUnicodeString(down, text.length, buffer.bytes);
        UniCharCount count = 0;
        CGEventKeyboardGetUnicodeString(down, 0, &count, NULL);
        CFRange current;
        if (count == text.length && stillFocused(app, field, pid) && selection(field, &current)
            && current.location == before.location && current.length == before.length
            && !IsSecureEventInputEnabled() && NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == pid) {
            CGEventSetFlags(down, 0);
            CGEventSetFlags(up, 0);
            CGEventPostToPid(pid, down);
            CGEventPostToPid(pid, up);
            sent = YES;
        }
    }
    if (down) CFRelease(down);
    if (up) CFRelease(up);
    if (!sent) return NO;

    // Verify that the selected range became the insertion point. Never read the contents of the field.
    for (int attempt = 0; attempt < 5; attempt++) {
        CFRange after;
        if (!selection(field, &after)) return NO;
        if (after.length == 0 && after.location == before.location + (CFIndex)text.length) {
            return YES;
        }
        [NSThread sleepForTimeInterval:0.02];
    }
    return NO;
}

static BOOL canCheckFocus(pid_t pid) {
    return pid > 0 && !IsSecureEventInputEnabled() && AXIsProcessTrusted()
        && NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == pid;
}

@interface TypingSession : NSObject <ZtickiesTypingService>
@end

@implementation TypingSession {
    AXUIElementRef _application;
    AXUIElementRef _field;
    pid_t _pid;
}

- (void)dealloc {
    if (_field) CFRelease(_field);
    if (_application) CFRelease(_application);
}

- (void)checkAccessWithPrompt:(BOOL)prompt reply:(void (^)(BOOL))reply {
    if (!prompt) {
        reply(AXIsProcessTrusted());
        return;
    }
    NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
    reply(AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options));
}

- (void)prepareProcess:(pid_t)pid reply:(void (^)(BOOL))reply {
    if (_application || !canCheckFocus(pid)) { reply(NO); return; }
    _pid = pid;
    _application = AXUIElementCreateApplication(pid);
    // An unresponsive destination must give the transcript back to Ztickies promptly.
    AXUIElementSetMessagingTimeout(_application, 0.15f);
    _field = focusedElement(_application);
    if (_field) AXUIElementSetMessagingTimeout(_field, 0.15f);
    reply(_field && isTextField(_field));
}

- (void)insertText:(NSString *)text reply:(void (^)(BOOL))reply {
    if (!_field || text.length == 0 || !canCheckFocus(_pid) || !isTextField(_field)) { reply(NO); return; }
    if (isSettable(_field, kAXSelectedTextAttribute)) {
        // Replace the selection, or insert at its empty range, without touching the clipboard.
        reply(stillFocused(_application, _field, _pid)
              && AXUIElementSetAttributeValue(_field, kAXSelectedTextAttribute,
                                              (__bridge CFStringRef)text) == kAXErrorSuccess);
    } else {
        reply(typeUnicode(text, _application, _field, _pid));
    }
}
@end

@interface TypingService : NSObject <NSXPCListenerDelegate>
@end

@implementation TypingService
- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)connection {
    // The private service keeps one original focus per connection and never returns content or AX metadata.
    connection.exportedInterface = [NSXPCInterface interfaceWithProtocol:@protocol(ZtickiesTypingService)];
    connection.exportedObject = [TypingSession new];
    [connection resume];
    return YES;
}
@end

int main(void) {
    @autoreleasepool {
        __attribute__((objc_precise_lifetime)) TypingService *service = [TypingService new];
        NSXPCListener *listener = [NSXPCListener serviceListener];
        listener.delegate = service;
        [listener resume];
    }
    return 0;
}
