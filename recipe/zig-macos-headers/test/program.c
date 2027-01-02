/* What packages use: CoreFoundation, file system events, IOKit, Security,
   libresolv and xnu's headers, compiled and linked with zig and
   share/zig-macos alone. On a Mac it prints "9 1 1 1 0". */
#include <CoreServices/CoreServices.h>
#include <IOKit/IOKitLib.h>
#include <Security/Security.h>
#include <mach/mach_vm.h>
#include <netinet/tcp_fsm.h>
#include <resolv.h>
#include <sasl/sasl.h>
#include <stdio.h>
#include <sys/vmmeter.h>
#include <tzfile.h>

int main(void) {
  CFTimeZoneRef tz = CFTimeZoneCreateWithName(NULL, CFSTR("Asia/Tokyo"), true);
  CFStringRef why = SecCopyErrorMessageString(errSecItemNotFound, NULL);
  io_service_t root = IORegistryGetRootEntry(kIOMasterPortDefault);
  unsigned char random[4];
  printf("%g %d %d %d %d\n", tz ? CFTimeZoneGetSecondsFromGMT(tz, 0) / 3600 : -1, why != NULL, root != 0,
         FSEventsGetCurrentEventId() != 0, SecRandomCopyBytes(kSecRandomDefault, 4, random) + res_init());
  return 0;
}
