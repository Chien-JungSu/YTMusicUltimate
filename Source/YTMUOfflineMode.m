#import "YTMUOfflineMode.h"
#import "YTMUAutoDownloader.h"
#import "YTMUOfflineBar.h"
#import <Network/Network.h>
#import <arpa/inet.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
#import <mach/mach.h>
#import <netdb.h>
#import <objc/runtime.h>
#import <stdatomic.h>
#import <sys/socket.h>
#import <unistd.h>

NSNotificationName const YTMUOfflineModeDidChange = @"YTMUOfflineModeDidChange";

static NSString *const kSettingsKey = @"YTMUltimate";
static NSString *const kModeKey = @"offlineMode";
static const int kNoConnection = 2; // The app's connection type
static const NSTimeInterval kLossDelay = 2; // Changing from Wi-Fi to mobile data takes a moment

@protocol YTMUReachability
- (void)setConnectionTypeOverride:(int)type; // This type also lets all requests of the app's services fail
- (void)clearConnectionTypeOverride;
@end

static atomic_bool isBlocking;
static BOOL isConnected = YES;
static NSHashTable *reachabilityControllers;
static NSHashTable<NSURLSession *> *sessions;

static NSDictionary *settings(void) {
    return [[NSUserDefaults standardUserDefaults] dictionaryForKey:kSettingsKey];
}

#pragma mark - Sockets

// Some libraries of the app don't use sessions, but sockets. They can only be reached by replacing the
// functions in the table of what the app imports.

static int (*originalConnect)(int, const struct sockaddr *, socklen_t);
static ssize_t (*originalSendto)(int, const void *, size_t, int, const struct sockaddr *, socklen_t);
static ssize_t (*originalSendmsg)(int, const struct msghdr *, int);
static int (*originalGetaddrinfo)(const char *, const char *, const struct addrinfo *, struct addrinfo **);

// Not the device itself, and not what only looks for devices nearby
static BOOL isRemote(const struct sockaddr *address) {
    if (!address) return NO;
    if (address->sa_family == AF_INET) {
        uint32_t ip = ntohl(((const struct sockaddr_in *)address)->sin_addr.s_addr);
        return ip >> 24 != 127 && ip >> 28 != 14 && ip != 0;
    }
    if (address->sa_family == AF_INET6) {
        const struct in6_addr *ip = &((const struct sockaddr_in6 *)address)->sin6_addr;
        return !IN6_IS_ADDR_LOOPBACK(ip) && !IN6_IS_ADDR_MULTICAST(ip) && !IN6_IS_ADDR_UNSPECIFIED(ip);
    }
    return NO;
}

static BOOL isConnectedToRemote(int socket) {
    struct sockaddr_storage address = {0};
    socklen_t length = sizeof(address);
    return getpeername(socket, (struct sockaddr *)&address, &length) == 0 && isRemote((struct sockaddr *)&address);
}

// The same error as without a network
static BOOL blocks(int socket, const struct sockaddr *address) {
    if (!atomic_load(&isBlocking)) return NO;
    int previousError = errno;
    BOOL isBlocked = address ? isRemote(address) : isConnectedToRemote(socket);
    errno = isBlocked ? ENETUNREACH : previousError;
    return isBlocked;
}

static int replacedConnect(int socket, const struct sockaddr *address, socklen_t length) {
    return blocks(socket, address) ? -1 : originalConnect(socket, address, length);
}

static ssize_t replacedSendto(int socket, const void *data, size_t size, int flags, const struct sockaddr *address, socklen_t length) {
    return blocks(socket, address) ? -1 : originalSendto(socket, data, size, flags, address, length);
}

static ssize_t replacedSendmsg(int socket, const struct msghdr *message, int flags) {
    return message && blocks(socket, message->msg_name) ? -1 : originalSendmsg(socket, message, flags);
}

static int replacedGetaddrinfo(const char *host, const char *service, const struct addrinfo *hints, struct addrinfo **result) {
    BOOL isLocal = !host || strcmp(host, "localhost") == 0 || (hints && hints->ai_flags & AI_NUMERICHOST);
    return atomic_load(&isBlocking) && !isLocal ? EAI_NONAME : originalGetaddrinfo(host, service, hints, result);
}

static void replaceImport(void **slot, void *replacement) {
    if (*slot == replacement) return;
    vm_address_t page = (vm_address_t)slot & ~((vm_address_t)vm_page_size - 1);
    if (vm_protect(mach_task_self(), page, vm_page_size, NO, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) return;
    *slot = replacement;
}

static void replaceImports(const struct mach_header_64 *header, intptr_t slide) {
    if (header->magic != MH_MAGIC_64) return;

    const struct segment_command_64 *linkedit = NULL;
    const struct symtab_command *symbolTable = NULL;
    const struct dysymtab_command *dynamicTable = NULL;
    const struct load_command *command = (const void *)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++, command = (const void *)((uintptr_t)command + command->cmdsize)) {
        if (command->cmd == LC_SYMTAB) symbolTable = (const void *)command;
        if (command->cmd == LC_DYSYMTAB) dynamicTable = (const void *)command;
        if (command->cmd == LC_SEGMENT_64 && strcmp(((const struct segment_command_64 *)command)->segname, SEG_LINKEDIT) == 0) linkedit = (const void *)command;
    }
    if (!linkedit || !symbolTable || !dynamicTable) return;

    uintptr_t base = (uintptr_t)slide + linkedit->vmaddr - linkedit->fileoff;
    const struct nlist_64 *symbols = (const void *)(base + symbolTable->symoff);
    const char *names = (const char *)(base + symbolTable->stroff);
    const uint32_t *indices = (const void *)(base + dynamicTable->indirectsymoff);

    command = (const void *)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++, command = (const void *)((uintptr_t)command + command->cmdsize)) {
        if (command->cmd != LC_SEGMENT_64) continue;
        const struct segment_command_64 *segment = (const void *)command;
        const struct section_64 *section = (const void *)(segment + 1);
        for (uint32_t j = 0; j < segment->nsects; j++, section++) {
            uint32_t type = section->flags & SECTION_TYPE;
            if (type != S_NON_LAZY_SYMBOL_POINTERS && type != S_LAZY_SYMBOL_POINTERS) continue;

            void **slots = (void **)((uintptr_t)slide + section->addr);
            for (uint32_t k = 0; k < section->size / sizeof(void *); k++) {
                uint32_t index = indices[section->reserved1 + k];
                if (index & (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS) || index >= symbolTable->nsyms) continue;
                const char *name = names + symbols[index].n_un.n_strx;
                if (strcmp(name, "_connect") == 0) replaceImport(&slots[k], replacedConnect);
                else if (strcmp(name, "_sendto") == 0) replaceImport(&slots[k], replacedSendto);
                else if (strcmp(name, "_sendmsg") == 0) replaceImport(&slots[k], replacedSendmsg);
                else if (strcmp(name, "_getaddrinfo") == 0) replaceImport(&slots[k], replacedGetaddrinfo);
            }
        }
    }
}

static void closeConnections(void) {
    int count = MIN(getdtablesize(), 4096);
    for (int descriptor = 0; descriptor < count; descriptor++) {
        // Not those for datagrams: reading returns nothing without an address then, which the app's QUIC
        // library doesn't expect and aborts. They end because nothing can be sent anymore.
        int type = 0;
        socklen_t length = sizeof(type);
        if (getsockopt(descriptor, SOL_SOCKET, SO_TYPE, &type, &length) != 0 || type != SOCK_STREAM || !isConnectedToRemote(descriptor)) continue;
        int yes = 1;
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
        shutdown(descriptor, SHUT_RDWR); // Its owner still has to close it
    }
}

#pragma mark - Sessions

static BOOL isRemoteTask(NSURLSessionTask *task) {
    NSURL *url = task.currentRequest.URL ?: task.originalRequest.URL;
    if (url.isFileURL || [url.scheme isEqualToString:@"data"]) return NO;
    return ![@[@"localhost", @"127.0.0.1", @"::1"] containsObject:url.host ?: @""];
}

static void replaceResume(Class taskClass) {
    static NSMutableSet *replacedClasses;
    if (!replacedClasses) replacedClasses = [NSMutableSet set];

    SEL selector = @selector(resume);
    for (Class class = taskClass; class && class != [NSObject class]; class = class_getSuperclass(class)) {
        Method method = class_getInstanceMethod(class, selector);
        BOOL isInherited = method == class_getInstanceMethod(class_getSuperclass(class), selector);
        NSString *name = NSStringFromClass(class);
        if (!method || isInherited || [replacedClasses containsObject:name]) continue;
        [replacedClasses addObject:name];

        void (*original)(id, SEL) = (void (*)(id, SEL))method_getImplementation(method);
        method_setImplementation(method, imp_implementationWithBlock(^(NSURLSessionTask *task) {
            // It ends with an error then, as soon as it is started
            if (atomic_load(&isBlocking) && isRemoteTask(task)) [task cancel];
            original(task, selector);
        }));
    }
}

#pragma mark -

// Only once it is needed
static void installBlocks(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURLSessionTask *task = [[NSURLSession sharedSession] dataTaskWithURL:[NSURL URLWithString:@"http://localhost"]];
        replaceResume([task class]);
        [task cancel];
        for (NSString *name in @[@"__NSCFLocalDownloadTask", @"__NSCFLocalUploadTask", @"__NSCFBackgroundDataTask", @"__NSCFBackgroundDownloadTask", @"__NSCFBackgroundUploadTask"]) {
            replaceResume(NSClassFromString(name));
        }

        originalConnect = dlsym(RTLD_DEFAULT, "connect");
        originalSendto = dlsym(RTLD_DEFAULT, "sendto");
        originalSendmsg = dlsym(RTLD_DEFAULT, "sendmsg");
        originalGetaddrinfo = dlsym(RTLD_DEFAULT, "getaddrinfo");
        if (!originalConnect || !originalSendto || !originalSendmsg || !originalGetaddrinfo) return;

        // The app and what is inside of it, the system's libraries stay as they are
        const char *app = NSBundle.mainBundle.bundlePath.fileSystemRepresentation;
        for (uint32_t i = 0; i < _dyld_image_count(); i++) {
            const char *path = _dyld_get_image_name(i);
            const struct mach_header *header = _dyld_get_image_header(i);
            if (!path || !header) continue;
            if (header->filetype != MH_EXECUTE && !strstr(path, app)) continue;
            replaceImports((const struct mach_header_64 *)header, _dyld_get_image_vmaddr_slide(i));
        }
    });
}

@implementation YTMUOfflineMode

+ (void)initialize {
    if (self != [YTMUOfflineMode class]) return;
    reachabilityControllers = [NSHashTable weakObjectsHashTable];
    sessions = [NSHashTable weakObjectsHashTable];
}

// It is turned off in the downloads, so without them it can't be on
+ (BOOL)isAvailable {
    return [settings()[@"YTMUltimateIsEnabled"] boolValue] && ![settings()[@"hideDownloadsTab"] boolValue];
}

+ (void)start {
    if ([settings()[kModeKey] boolValue] && [self isAvailable]) {
        atomic_store(&isBlocking, true);
        installBlocks();
    }

    static nw_path_monitor_t monitor;
    monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(monitor, dispatch_get_main_queue());
    __block BOOL isFirst = YES;
    __block NSUInteger count = 0;
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
        nw_path_status_t status = nw_path_get_status(path);
        BOOL isOnline = status == nw_path_status_satisfied || status == nw_path_status_satisfiable;
        NSUInteger current = ++count;
        if (isOnline || isFirst) {
            [self setIsConnected:isOnline];
        } else {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kLossDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (current == count) [self setIsConnected:NO];
            });
        }
        isFirst = NO;
    });
    nw_path_monitor_start(monitor);
}

+ (BOOL)isConnected {
    return isConnected;
}

+ (void)setIsConnected:(BOOL)connected {
    if (isConnected == connected) return;
    isConnected = connected;
    [self updatePlayers];
    [[NSNotificationCenter defaultCenter] postNotificationName:YTMUOfflineModeDidChange object:nil];
}

+ (BOOL)isOn {
    return atomic_load(&isBlocking);
}

+ (void)setIsOn:(BOOL)isOn {
    if (isOn == self.isOn) return;
    NSMutableDictionary *newSettings = [settings() mutableCopy] ?: [NSMutableDictionary dictionary];
    newSettings[kModeKey] = @(isOn);
    [[NSUserDefaults standardUserDefaults] setObject:newSettings forKey:kSettingsKey];

    if (isOn) {
        installBlocks();
        [YTMUOfflineBar takeOverFromApp]; // While it still plays
        [[YTMUAutoDownloader sharedInstance] pauseApp];
    }
    atomic_store(&isBlocking, isOn);
    if (!isOn) [self updatePlayers];

    NSArray<id<YTMUReachability>> *controllers;
    NSArray<NSURLSession *> *openSessions;
    @synchronized (self) {
        controllers = reachabilityControllers.allObjects;
        openSessions = sessions.allObjects;
    }
    for (id<YTMUReachability> controller in controllers) [self updateReachabilityController:controller];

    if (isOn) {
        for (NSURLSession *session in [openSessions arrayByAddingObject:[NSURLSession sharedSession]]) {
            [session getAllTasksWithCompletionHandler:^(NSArray<NSURLSessionTask *> *tasks) {
                for (NSURLSessionTask *task in tasks) {
                    if (self.isOn && isRemoteTask(task)) [task cancel];
                }
            }];
        }
        closeConnections();
    }
    [[YTMUAutoDownloader sharedInstance] settingsDidChange]; // Stops what it downloads, or goes on with it
    [[NSNotificationCenter defaultCenter] postNotificationName:YTMUOfflineModeDidChange object:nil];
}

+ (void)updateReachabilityController:(id<YTMUReachability>)controller {
    if (self.isOn) {
        [controller setConnectionTypeOverride:kNoConnection];
    } else {
        [controller clearConnectionTypeOverride];
    }
}

+ (void)addReachabilityController:(id)controller {
    if (![controller respondsToSelector:@selector(setConnectionTypeOverride:)] || ![controller respondsToSelector:@selector(clearConnectionTypeOverride)]) return;
    @synchronized (self) {
        [reachabilityControllers addObject:controller];
    }
    if (self.isOn) [self updateReachabilityController:controller];
}

+ (void)addSession:(NSURLSession *)session {
    if (!session) return;
    @synchronized (self) {
        [sessions addObject:session];
    }
}

+ (BOOL)isOffline {
    return self.isOn || !isConnected;
}

+ (void)updatePlayers {
    if (self.isOffline) {
        [YTMUOfflineBar takeOverFromApp];
    } else {
        [YTMUOfflineBar returnToApp];
    }
}

+ (BOOL)isTabDisabled:(NSString *)pivotIdentifier {
    return self.isOffline && ![pivotIdentifier isEqualToString:@"FEytmu_downloads"] && [self isAvailable];
}

@end
