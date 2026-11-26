#!/bin/bash
set -euo pipefail

app=${1:?pass the built Ztickies.app}
helper="$app/Contents/XPCServices/ZtickiesTyping.xpc"
binary="$helper/Contents/MacOS/ZtickiesTyping"
[[ -x "$binary" ]] || { echo "FAIL: no embedded Ztickies typing helper" >&2; exit 1; }
codesign --verify --strict "$helper"
entitlements="$(codesign -d --entitlements - "$helper" 2>/dev/null)"
if [[ -n "$entitlements" ]]; then
    echo "FAIL: the typing helper must have no entitlements." >&2
    exit 1
fi

# A positive list catches any new direct dependency or imported API, including URL sessions, Network,
# sockets and dynamic symbol resolution. The helper uses AppKit for the foreground PID and XPC for IPC.
libraries="$(otool -L "$binary" | awk 'NR > 1 {print $1}')"
frameworks='(AppKit|ApplicationServices|Carbon|CoreFoundation|CoreGraphics|Foundation)'
system_libraries='/usr/lib/(libSystem\.B|libobjc\.A)\.dylib'
extra_libraries="$(printf '%s\n' "$libraries" | grep -Evx \
    "/System/Library/Frameworks/${frameworks}\.framework/Versions/[A-Z]/${frameworks}|$system_libraries" || true)"
if [[ -n "$extra_libraries" ]]; then
    printf 'FAIL: unexpected typing-helper libraries:\n%s\n' "$extra_libraries" >&2
    exit 1
fi

imports="$(nm -ju "$binary")"
allowed=(
    '_AXIsProcessTrusted(WithOptions)?'
    '_AXUIElement(CopyAttributeValue|CreateApplication|GetTypeID|IsAttributeSettable|SetAttributeValue|SetMessagingTimeout)'
    '_AXValue(GetTypeID|GetValue)'
    '_CG(PreflightPostEventAccess|Event(CreateKeyboardEvent|Keyboard(Get|Set)UnicodeString|PostToPid|SetFlags))'
    '_CF(Equal|GetTypeID|Release)'
    '_IsSecureEventInputEnabled'
    '_kAXTrustedCheckOptionPrompt'
    '_OBJC_CLASS_\$_(NSArray|NSDictionary|NSMutableData|NSObject|NSString|NSThread|NSWorkspace|NSXPCInterface|NSXPCListener)'
    '_OBJC_METACLASS_\$_NSObject'
    '___CFConstantStringClassReference|___kCFBoolean(True|False)|___stack_chk_(fail|guard)|__objc_empty_cache'
    '_objc_(autoreleasePool(Pop|Push)|autoreleaseReturnValue|msgSend(Super2)?(\$[A-Za-z0-9_:]+)?)'
    '_objc_(claimAutoreleasedReturnValue|opt_(class|isKindOfClass|new)|release|retain|retainAutorelease(dReturnValue)?|storeStrong)'
)
extra_symbols="$(printf '%s\n' "$imports" | grep -Evx -f <(printf '%s\n' "${allowed[@]}") || true)"
if [[ -n "$extra_symbols" ]]; then
    printf 'FAIL: unexpected typing-helper symbols:\n%s\n' "$extra_symbols" >&2
    exit 1
fi

# Objective-C sends messages by name; a disallowed networking method might not add an imported symbol.
names="$(strings -a "$binary")"
if printf '%s\n' "$names" | grep -Ei 'NSURL(Session|Connection|Request|Protocol|Download)|URLSession|CFSocket|CFHTTP|nw_(connection|listener|path|browser)|Network\.framework|WebKit\.framework|registerForRemoteNotifications|open(URL|File):|ContentsOfURL|initWithURL|writeToURL|NSPasteboard'; then
    echo "FAIL: networking or clipboard API in the typing helper." >&2
    exit 1
fi
echo "Typing helper: private signed XPC service with no entitlements or networking imports."
