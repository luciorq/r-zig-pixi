/* Objective-C against AppKit's stub and libobjc's; prints nothing, 0 when
   the class answers. */
#import <AppKit/AppKit.h>

int main(void) {
  @autoreleasepool {
    return [[NSWorkspace sharedWorkspace] runningApplications] == nil;
  }
}
