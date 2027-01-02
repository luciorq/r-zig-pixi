/*
 * AppKit/AppKit.h for r-zig: the running applications, nothing else of
 * AppKit.
 *
 * Not Apple's header, which is in no open source release and which
 * r-zig does not replace: written for r-zig from the public
 * documentation of these few classes (developer.apple.com/documentation/
 * appkit/nsworkspace, .../nsrunningapplication, .../foundation/nsarray,
 * nsstring, nsurl, nsdate). MIT, as r-zig.
 *
 * It is here because ps, and pak which carries a copy of ps, compile one
 * Objective-C file that lists the running applications
 * (src/arch/macos/apps.m, ps::ps_apps()); without it neither installs on a
 * Mac that has no Apple SDK. A source that needs another part of AppKit,
 * or Foundation, needs Apple's SDK.
 */
#ifndef ZIG_MACOS_APPKIT_H
#define ZIG_MACOS_APPKIT_H

#ifndef __OBJC__
#error "AppKit/AppKit.h is for Objective-C sources"
#endif

#include <CoreFoundation/CoreFoundation.h>
#import <objc/NSObject.h>
#include <sys/types.h>

CF_ASSUME_NONNULL_BEGIN

@interface NSString : NSObject
@property (readonly) NSUInteger length;
@property (nullable, readonly) const char *UTF8String;
@end

@interface NSDate : NSObject
@end

@interface NSURL : NSObject
@property (nullable, readonly, copy) NSString *absoluteString;
@end

@interface NSArray<__covariant ObjectType> : NSObject
@property (readonly) NSUInteger count;
- (ObjectType)objectAtIndex:(NSUInteger)index;
@end

typedef enum NSApplicationActivationPolicy : NSInteger {
    NSApplicationActivationPolicyRegular,
    NSApplicationActivationPolicyAccessory,
    NSApplicationActivationPolicyProhibited
} NSApplicationActivationPolicy;

@interface NSRunningApplication : NSObject
@property (readonly, getter=isTerminated) BOOL terminated;
@property (readonly, getter=isFinishedLaunching) BOOL finishedLaunching;
@property (readonly, getter=isHidden) BOOL hidden;
@property (readonly, getter=isActive) BOOL active;
@property (readonly) NSApplicationActivationPolicy activationPolicy;
@property (nullable, readonly, copy) NSString *localizedName;
@property (nullable, readonly, copy) NSString *bundleIdentifier;
@property (nullable, readonly, copy) NSURL *bundleURL;
@property (nullable, readonly, copy) NSURL *executableURL;
@property (readonly) pid_t processIdentifier;
@property (nullable, readonly, copy) NSDate *launchDate;
@property (readonly) NSInteger executableArchitecture;
@end

@interface NSWorkspace : NSObject
@property (class, readonly, strong) NSWorkspace *sharedWorkspace;
@property (readonly, copy) NSArray<NSRunningApplication *> *runningApplications;
@end

CF_ASSUME_NONNULL_END

#endif /* ZIG_MACOS_APPKIT_H */
