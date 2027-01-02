#import "YTMUAudioRoute.h"
#import "YTMUSoundLog.h"
#import <Foundation/Foundation.h>
#import <Network/Network.h>
#import <arpa/inet.h>
#import <ifaddrs.h>
#import <net/if.h>
#import <netinet/in.h>
#import <sys/socket.h>
#import <unistd.h>

// The app looks for devices with multicasts, which need an entitlement from Apple that an app loses when
// it is signed again. iOS then refuses them, whatever the user has allowed: the app says that it has no
// access to the local network, and finds nothing. Packets to single addresses only need that permission.
// - The permission is checked with a packet to the router.
// - Cast devices are searched by the system (Bonjour). Casting/allow.sh adds the names it needs to Info.plist.
// - TVs that only support DIAL can't be found like that, so every address of the network is asked.

static const in_port_t kSSDPPort = 1900;
static const NSUInteger kMaxHosts = 254;
static const NSTimeInterval kFullSearchInterval = 300; // Between two times that every address is asked
static const NSTimeInterval kShortFullSearchInterval = 15; // While the user looks for a device
static const NSUInteger kSearchRounds = 3; // As many as the multicasts of the app
static const useconds_t kPauseBetweenRounds = 200000;
static const useconds_t kPauseBetweenHosts = 1000;

typedef NS_ENUM(NSInteger, YTMUPermission) {
    YTMUPermissionAllowed = 1,
    YTMUPermissionDenied = 2,
};

@interface DIALSSDPClient : NSObject
@property (nonatomic) NSTimeInterval SSDPMSearchInterval;
@end

#pragma mark - Network

// Of the Wi-Fi, in the byte order of the network
static BOOL getWiFiAddress(in_addr_t *address, in_addr_t *mask) {
    struct ifaddrs *interfaces = NULL;
    if (getifaddrs(&interfaces) != 0) return NO;
    BOOL isFound = NO;
    for (struct ifaddrs *interface = interfaces; interface && !isFound; interface = interface->ifa_next) {
        if (!interface->ifa_addr || !interface->ifa_netmask || interface->ifa_addr->sa_family != AF_INET) continue;
        if (!(interface->ifa_flags & IFF_UP) || strcmp(interface->ifa_name, "en0") != 0) continue;
        *address = ((struct sockaddr_in *)interface->ifa_addr)->sin_addr.s_addr;
        *mask = ((struct sockaddr_in *)interface->ifa_netmask)->sin_addr.s_addr;
        isFound = YES;
    }
    freeifaddrs(interfaces);
    return isFound;
}

static NSString *textOfAddress(in_addr_t address) {
    char text[INET_ADDRSTRLEN];
    return inet_ntop(AF_INET, &address, text, sizeof(text)) ? @(text) : nil;
}

// All the others in the network, or the ones near to the phone if it is a large one
static NSArray<NSString *> *otherHosts(in_addr_t address, in_addr_t mask) {
    uint32_t own = ntohl(address), hostBits = ~ntohl(mask);
    if (hostBits > kMaxHosts + 1) hostBits = kMaxHosts + 1;
    uint32_t network = own & ~hostBits;
    NSMutableArray<NSString *> *hosts = [NSMutableArray array];
    for (uint32_t host = 1; host < hostBits; host++) {
        NSString *text = network + host != own ? textOfAddress(htonl(network + host)) : nil;
        if (text) [hosts addObject:text];
    }
    return hosts;
}

static BOOL sendPacket(int descriptor, NSData *data, NSString *host) {
    struct sockaddr_in address = {0};
#ifdef __APPLE__
    address.sin_len = sizeof(address);
#endif
    address.sin_family = AF_INET;
    address.sin_port = htons(kSSDPPort);
    if (inet_pton(AF_INET, host.UTF8String, &address.sin_addr) != 1) return NO;
    return sendto(descriptor, data.bytes, data.length, 0, (struct sockaddr *)&address, sizeof(address)) >= 0;
}

#pragma mark - Permission

// The router is always there. An address without a device may be refused like one without permission.
static NSArray<NSString *> *routers(void) {
    static NSArray<NSString *> *addresses;
    static nw_path_monitor_t monitor;
    static dispatch_semaphore_t firstUpdate;
    static dispatch_once_t onceToken;
    static NSObject *lock;
    dispatch_once(&onceToken, ^{
        lock = [NSObject new];
        firstUpdate = dispatch_semaphore_create(0);
        monitor = nw_path_monitor_create_with_type(nw_interface_type_wifi);
        nw_path_monitor_set_queue(monitor, dispatch_queue_create("com.ytmusicultimate.casting", DISPATCH_QUEUE_SERIAL));
        nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
            NSMutableArray<NSString *> *found = [NSMutableArray array];
            nw_path_enumerate_gateways(path, ^bool(nw_endpoint_t gateway) {
                char *text = nw_endpoint_copy_address_string(gateway);
                if (text && !strchr(text, ':')) [found addObject:@(text)];
                free(text);
                return true;
            });
            @synchronized (lock) {
                addresses = found;
            }
            dispatch_semaphore_signal(firstUpdate);
        });
        nw_path_monitor_start(monitor);
        dispatch_semaphore_wait(firstUpdate, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC));
    });
    @synchronized (lock) {
        return addresses ?: @[];
    }
}

static BOOL canReachHosts(NSArray<NSString *> *hosts) {
    int descriptor = socket(AF_INET, SOCK_DGRAM, 0);
    if (descriptor < 0) return NO;
    BOOL isReached = NO;
    for (NSString *host in hosts) {
        // Also if it is known not to answer, as iOS would have refused it before
        if (sendPacket(descriptor, [NSData data], host) || errno == EHOSTDOWN) isReached = YES;
        if (isReached) break;
    }
    close(descriptor);
    return isReached;
}

%hook MDXLocalNetworkPermissionsImpl
- (NSInteger)sendMSearchRequest {
    NSInteger permission = %orig;
    in_addr_t address, mask;
    if (permission != YTMUPermissionDenied || !getWiFiAddress(&address, &mask)) return permission;

    NSArray<NSString *> *hosts = otherHosts(address, mask);
    NSMutableArray<NSString *> *reachable = [routers() mutableCopy];
    if (hosts.count > 0) [reachable addObjectsFromArray:@[hosts.firstObject, hosts.lastObject]];
    return canReachHosts(reachable) ? YTMUPermissionAllowed : YTMUPermissionDenied;
}
%end

#pragma mark - Cast

%hook GCKCastDeviceMDNSScanner
+ (id)createMDNSServiceBrowserWithCustomMulticastEnabled:(BOOL)customMulticastEnabled useUnicastQueries:(BOOL)useUnicastQueries networkReachability:(id)networkReachability rescanInterval:(NSTimeInterval)rescanInterval deviceTimeoutInterval:(NSTimeInterval)deviceTimeoutInterval {
    // Only there in an IPA that was built for sideloading. The system refuses to search without it.
    NSArray *services = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSBonjourServices"];
    BOOL canUseSystem = [services isKindOfClass:[NSArray class]] && [services containsObject:@"_googlecast._tcp"];
    return %orig(customMulticastEnabled && !canUseSystem, useUnicastQueries, networkReachability, rescanInterval, deviceTimeoutInterval);
}
%end

#pragma mark - DIAL

static NSMutableSet<NSString *> *answeringHosts; // That are asked each time, as the app removes a TV that doesn't answer
static in_addr_t searchedNetwork;
static NSTimeInterval lastFullSearch;

static NSObject *searchLock(void) {
    static NSObject *lock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lock = [NSObject new];
        answeringHosts = [NSMutableSet set];
    });
    return lock;
}

static NSData *searchRequest(NSString *host) {
    NSString *request = [NSString stringWithFormat:@"M-SEARCH * HTTP/1.1\r\nHOST: %@:%d\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: urn:dial-multiscreen-org:service:dial:1\r\n\r\n", host, kSSDPPort];
    return [request dataUsingEncoding:NSUTF8StringEncoding];
}

// Asks more than once, as packets may get lost, above all the first one to an address
static BOOL searchHosts(int descriptor, NSArray<NSString *> *hosts) {
    BOOL isSent = NO;
    for (NSUInteger round = 0; round < kSearchRounds; round++) {
        if (round > 0) usleep(kPauseBetweenRounds);
        for (NSString *host in hosts) {
            if (NSThread.currentThread.isCancelled) return NO;
            // Some only know the text of the multicast
            if (sendPacket(descriptor, searchRequest(round == 0 ? @"239.255.255.250" : host), host)) isSent = YES;
            usleep(kPauseBetweenHosts);
        }
    }
    return isSent;
}

static NSArray<NSString *> *hostsToSearch(in_addr_t address, in_addr_t mask, NSTimeInterval interval, NSTimeInterval now) {
    @synchronized (searchLock()) {
        if (searchedNetwork != address) {
            searchedNetwork = address;
            lastFullSearch = 0;
            [answeringHosts removeAllObjects];
        }
        NSTimeInterval fullInterval = interval <= 5 ? kShortFullSearchInterval : kFullSearchInterval;
        // So many packets could interrupt the sound that goes over the same network
        BOOL isTooEarly = YTMUAudioRoute.isAirPlay || (lastFullSearch > 0 && now - lastFullSearch < fullInterval);
        if (isTooEarly) return answeringHosts.allObjects;
        lastFullSearch = now;
        NSArray<NSString *> *hosts = otherHosts(address, mask);
        YTMUSoundNote("search", hosts.count);
        return hosts;
    }
}

static void rememberHostOfResponse(NSString *response) {
    if (![response isKindOfClass:[NSString class]]) return;
    NSRange range = [response rangeOfString:@"(?<=://)[0-9]+(\\.[0-9]+){3}" options:NSRegularExpressionSearch];
    if (range.location == NSNotFound) return;
    @synchronized (searchLock()) {
        [answeringHosts addObject:[response substringWithRange:range]];
    }
}

%hook DIALSSDPClient
// In a thread of its own. The app then waits two seconds for the answers, which also come to this socket.
- (BOOL)sendMsearchRequestOnSocket:(int)descriptor {
    if (%orig) return YES;
    in_addr_t address, mask;
    if (NSThread.currentThread.isCancelled || !getWiFiAddress(&address, &mask)) return NO;

    NSArray<NSString *> *hosts = hostsToSearch(address, mask, self.SSDPMSearchInterval, NSProcessInfo.processInfo.systemUptime);
    return hosts.count == 0 || searchHosts(descriptor, hosts);
}

- (void)handleMsearchResponse:(NSString *)response {
    rememberHostOfResponse(response);
    %orig;
}
%end
