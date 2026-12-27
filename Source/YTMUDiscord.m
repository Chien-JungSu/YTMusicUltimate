#import "YTMUDiscord.h"
#import "YTMUDiscordSDK.h"
#import "YTMUAutoDownloader.h"
#import "YTMUOfflineMode.h"
#import "YTMUOfflinePlayer.h"
#import "Headers/Localization.h"
#import <Security/Security.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>

NSNotificationName const YTMUDiscordDidChange = @"YTMUDiscordDidChange";

static const uint64_t kApplicationID = 1586656627149242487; // Also read by Discord/add.sh
static NSString *const kSettingsKey = @"YTMUltimate";
static NSString *const kOnKey = @"discordActivity";
static NSString *const kKeychainService = @"YTMUltimateDiscord";

static const NSTimeInterval kTick = 0.25;
static const NSTimeInterval kPauseDelay = 2; // Between two songs nothing plays for a moment
static const NSTimeInterval kDisconnectDelay = 8;
static const NSTimeInterval kUpdateInterval = 4; // Discord allows five updates in 20 seconds
static const NSTimeInterval kTimeTolerance = 3;
static const NSTimeInterval kRefreshMargin = 24 * 60 * 60; // A token is valid for a week
static const NSTimeInterval kFirstRetryDelay = 10;
static const NSTimeInterval kLastRetryDelay = 300;
static const NSTimeInterval kErrorDelay = 30;
static const int32_t kAuthenticationFailed = 4004; // Close code of Discord's gateway
static const NSUInteger kMaxTextLength = 128;
static const NSUInteger kMaxURLLength = 300;

@interface YTMUDiscordSong : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *coverURL;
@property (nonatomic) NSTimeInterval start; // Since 1970
@property (nonatomic) NSTimeInterval duration; // 0 if unknown
@end

@implementation YTMUDiscordSong

- (BOOL)looksLike:(YTMUDiscordSong *)song {
    return song && [self.title isEqualToString:song.title] && [self.artist isEqualToString:song.artist]
        && (self.coverURL == song.coverURL || [self.coverURL isEqualToString:song.coverURL])
        && fabs(self.start - song.start) < kTimeTolerance && fabs(self.duration - song.duration) < kTimeTolerance;
}

@end

static YTMUDiscordSDK sdk;
static BOOL isLoaded;
static YTMUDiscordObject client;
static NSTimer *timer;
static NSUInteger tickCount;
static NSTimeInterval runUntil; // Lets a log out finish

static NSDictionary *tokens; // access, refresh, expires
static BOOL isLoggingIn;
static uintptr_t loginNumber; // Answers to older attempts are ignored
static NSString *verifier;
static NSString *lastError;

static BOOL isActive; // Connected, or on the way
static BOOL isReady;
static BOOL isRefreshing;
static uintptr_t connectionNumber;
static NSTimeInterval nextAttempt;
static NSTimeInterval retryDelay = kFirstRetryDelay;

static YTMUDiscordSong *shownSong;
static NSTimeInterval lastUpdate;
static NSTimeInterval lastPlayed;
static UIBackgroundTaskIdentifier backgroundTask; // 0 is none, like UIBackgroundTaskInvalid

static NSTimeInterval now(void) {
    return [NSDate date].timeIntervalSince1970;
}

#pragma mark - Strings and results

// Only valid as long as the string, which the SDK copies
static YTMUDiscordString sdkString(NSString *string) {
    const char *text = string.UTF8String ?: "";
    return (YTMUDiscordString){(uint8_t *)text, strlen(text)};
}

// Also frees it
static NSString *takeString(YTMUDiscordString string) {
    NSString *text = string.ptr ? [[NSString alloc] initWithBytes:string.ptr length:string.size encoding:NSUTF8StringEncoding] : nil;
    if (string.ptr) sdk.Free(string.ptr);
    return text ?: @"";
}

// Also frees it. The error is nil if it was successful.
static NSString *takeError(YTMUDiscordObject *result, int *httpStatus) {
    if (httpStatus) *httpStatus = sdk.ClientResult_Status(result);
    NSString *error;
    if (!sdk.ClientResult_Successful(result)) {
        YTMUDiscordString text = {0};
        sdk.ClientResult_ToString(result, &text);
        error = takeString(text);
        if (error.length > 200) error = [error substringToIndex:[error rangeOfComposedCharacterSequenceAtIndex:200].location];
        if (error.length == 0) error = @"?";
    }
    sdk.ClientResult_Drop(result);
    return error;
}

static void freeNothing(void *data) {}

// Discord only accepts 2 to 128 characters
static NSString *activityText(NSString *text) {
    if (text.length > kMaxTextLength) text = [text substringToIndex:[text rangeOfComposedCharacterSequenceAtIndex:kMaxTextLength - 1].location];
    return text.length == 1 ? [text stringByAppendingString:@"\u200b"] : text;
}

#pragma mark - Tokens

static NSMutableDictionary *keychainQuery(void) {
    return [@{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kKeychainService,
        (__bridge id)kSecAttrAccount: @"tokens"
    } mutableCopy];
}

static NSDictionary *savedTokens(void) {
    NSMutableDictionary *query = keychainQuery();
    query[(__bridge id)kSecReturnData] = @YES;
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) != errSecSuccess) return nil;
    NSData *data = CFBridgingRelease(result);
    NSDictionary *saved = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    BOOL isValid = [saved isKindOfClass:[NSDictionary class]] && [saved[@"access"] isKindOfClass:[NSString class]]
        && [saved[@"refresh"] isKindOfClass:[NSString class]] && [saved[@"expires"] isKindOfClass:[NSNumber class]];
    return isValid ? saved : nil;
}

static void setTokens(NSDictionary *newTokens) {
    (void)YTMUDiscord.isLoggedIn; // Reads the saved ones, which would replace these later
    tokens = newTokens;
    NSMutableDictionary *query = keychainQuery();
    SecItemDelete((__bridge CFDictionaryRef)query);
    if (!newTokens) return;

    query[(__bridge id)kSecValueData] = [NSJSONSerialization dataWithJSONObject:newTokens options:0 error:nil];
    // Songs also change while the device is locked
    query[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    OSStatus status = SecItemAdd((__bridge CFDictionaryRef)query, NULL);
    if (status != errSecSuccess) lastError = [NSString stringWithFormat:@"Keychain %d", (int)status]; // Lost with the next launch
}

static NSDictionary *tokensFromAnswer(NSString *access, NSString *refresh, int32_t expiresIn) {
    return @{@"access": access, @"refresh": refresh, @"expires": @(now() + expiresIn)};
}

@interface YTMUDiscord ()
+ (void)didChange;
+ (void)updateTimer;
+ (void)disconnect;
+ (void)failWithError:(NSString *)error;
+ (void)refreshTokens;
+ (void)connectWithTokens;
@end

#pragma mark - Answers of the SDK

// All of them arrive in RunCallbacks, so on the main thread

static void didUpdateToken(YTMUDiscordObject *result, void *data) {
    NSString *error = takeError(result, NULL);
    if (!isActive || (uintptr_t)data != connectionNumber) return;
    if (error) {
        [YTMUDiscord failWithError:error];
    } else if (sdk.Client_GetStatus(&client) == YTMUDiscordConnectionDisconnected) {
        sdk.Client_Connect(&client); // Otherwise the token was only replaced
    }
}

static void didRefreshToken(YTMUDiscordObject *result, YTMUDiscordString access, YTMUDiscordString refresh, int type, int32_t expiresIn, YTMUDiscordString scopes, void *data) {
    int httpStatus = 0;
    NSString *error = takeError(result, &httpStatus);
    NSString *accessToken = takeString(access), *refreshToken = takeString(refresh);
    takeString(scopes);

    isRefreshing = NO;
    if (!tokens || (uintptr_t)data != loginNumber) return; // Logged out, or in again

    if (!error) {
        // Even if nothing plays anymore, the old ones can't be used again
        setTokens(tokensFromAnswer(accessToken, refreshToken, expiresIn));
        if (isActive) [YTMUDiscord connectWithTokens];
    } else if (httpStatus == 400 || httpStatus == 401) {
        [YTMUDiscord disconnect];
        setTokens(nil);
        lastError = LOC(@"DISCORD_LOGIN_ENDED");
        [YTMUDiscord didChange];
    } else {
        [YTMUDiscord failWithError:error];
    }
}

static void tokenWillExpire(void *data) {
    if (isActive) [YTMUDiscord refreshTokens];
}

static void didChangeStatus(int status, int error, int32_t detail, void *data) {
    isReady = status == YTMUDiscordConnectionReady;
    if (isReady) {
        shownSong = nil;
        lastError = nil;
        retryDelay = kFirstRetryDelay;
    } else if (status == YTMUDiscordConnectionDisconnected && isActive) {
        if (tokens && detail == kAuthenticationFailed) {
            NSMutableDictionary *expired = [tokens mutableCopy];
            expired[@"expires"] = @0; // The next attempt gets a new one first
            tokens = expired;
        }
        [YTMUDiscord failWithError:[NSString stringWithFormat:@"%d, %d", error, detail]];
    }
    [YTMUDiscord didChange];
}

static void didGetToken(YTMUDiscordObject *result, YTMUDiscordString access, YTMUDiscordString refresh, int type, int32_t expiresIn, YTMUDiscordString scopes, void *data) {
    NSString *error = takeError(result, NULL);
    NSString *accessToken = takeString(access), *refreshToken = takeString(refresh);
    takeString(scopes);
    if (!isLoggingIn || (uintptr_t)data != loginNumber) return;

    isLoggingIn = NO;
    verifier = nil;
    lastError = error;
    if (!error) {
        [YTMUDiscord disconnect]; // Perhaps it was another account
        setTokens(tokensFromAnswer(accessToken, refreshToken, expiresIn));
        nextAttempt = 0;
        YTMUDiscord.isOn = YES;
    }
    [YTMUDiscord didChange];
}

static void didAuthorize(YTMUDiscordObject *result, YTMUDiscordString code, YTMUDiscordString redirect, void *data) {
    NSString *error = takeError(result, NULL);
    NSString *codeText = takeString(code), *redirectText = takeString(redirect);
    if (!isLoggingIn || (uintptr_t)data != loginNumber) return;

    if (error) {
        isLoggingIn = NO;
        verifier = nil;
        lastError = error;
        [YTMUDiscord didChange];
        return;
    }
    sdk.Client_GetToken(&client, kApplicationID, sdkString(codeText), sdkString(verifier), sdkString(redirectText), didGetToken, freeNothing, data);
}

static void didUpdateActivity(YTMUDiscordObject *result, void *data) {
    NSString *error = takeError(result, NULL);
    if (error) {
        shownSong = nil; // Tries it again later
        lastUpdate = now() + kErrorDelay;
    }
    if (error == lastError || [error isEqualToString:lastError]) return;
    lastError = error;
    [YTMUDiscord didChange];
}

static void didRevoke(YTMUDiscordObject *result, void *data) {
    takeError(result, NULL);
}

@implementation YTMUDiscord

#pragma mark - Settings

+ (NSString *)path {
    return [[NSBundle mainBundle].privateFrameworksPath stringByAppendingPathComponent:@"discord_partner_sdk.framework/discord_partner_sdk"];
}

+ (BOOL)isAvailable {
    static BOOL isAvailable;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        isAvailable = [[NSFileManager defaultManager] fileExistsAtPath:[self path]];
    });
    return isAvailable;
}

+ (BOOL)isOn {
    NSDictionary *settings = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kSettingsKey];
    return self.isAvailable && [settings[@"YTMUltimateIsEnabled"] boolValue] && [settings[kOnKey] boolValue];
}

+ (void)setIsOn:(BOOL)isOn {
    if (isOn && !self.isLoggedIn) {
        [self logIn];
        return;
    }
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *settings = [NSMutableDictionary dictionaryWithDictionary:[defaults dictionaryForKey:kSettingsKey]];
    settings[kOnKey] = @(isOn);
    [defaults setObject:settings forKey:kSettingsKey];

    if (!isOn) {
        lastError = nil;
        [self disconnect];
    }
    [self updateTimer];
    [self didChange];
}

+ (BOOL)isLoggedIn {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (self.isAvailable) tokens = savedTokens();
    });
    return tokens != nil;
}

+ (NSString *)status {
    NSString *status;
    if (isLoggingIn) {
        status = LOC(@"DISCORD_LOGGING_IN");
    } else if (!self.isLoggedIn) {
        status = LOC(@"DISCORD_LOGGED_OUT");
    } else if (!self.isOn) {
        status = LOC(@"DISCORD_LOGGED_IN");
    } else {
        status = isReady ? LOC(@"DISCORD_CONNECTED") : isActive ? LOC(@"DISCORD_CONNECTING") : LOC(@"DISCORD_WAITING");
    }
    return lastError ? [NSString stringWithFormat:@"%@\n%@", status, lastError] : status;
}

+ (void)didChange {
    [[NSNotificationCenter defaultCenter] postNotificationName:YTMUDiscordDidChange object:nil];
}

+ (void)load {
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updateTimer) name:UIApplicationDidFinishLaunchingNotification object:nil];
}

#pragma mark - Timer

+ (void)updateTimer {
    BOOL isNeeded = (self.isOn && self.isLoggedIn) || isLoggingIn || now() < runUntil
        || (isLoaded && sdk.Client_GetStatus(&client) != YTMUDiscordConnectionDisconnected);
    if (isNeeded == (timer != nil)) return;

    [timer invalidate];
    timer = nil;
    if (!isNeeded) return;
    timer = [NSTimer timerWithTimeInterval:kTick target:self selector:@selector(tick) userInfo:nil repeats:YES];
    timer.tolerance = kTick / 2;
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
}

+ (void)tick {
    if (isLoaded) sdk.RunCallbacks();
    if (++tickCount % 4 != 0) return;
    [self update];
    [self updateTimer];
}

#pragma mark - Account

+ (BOOL)loadSDK {
    if (isLoaded) return YES;
    if (!self.isAvailable) return NO;

    void *library = dlopen([self path].fileSystemRepresentation, RTLD_NOW);
    if (!library) {
        lastError = @(dlerror() ?: "dlopen");
        return NO;
    }
#define X(name, result, parameters) \
    sdk.name = (result (*) parameters)dlsym(library, "Discord_" #name); \
    if (!sdk.name) { \
        lastError = @"Discord_" #name; \
        return NO; \
    }
    YTMU_DISCORD_FUNCTIONS(X)
#undef X

    sdk.Client_Init(&client);
    sdk.Client_SetEngineManagedAudioSession(&client, true); // It has nothing to do with the audio here
    sdk.Client_SetStatusChangedCallback(&client, didChangeStatus, freeNothing, NULL);
    sdk.Client_SetTokenExpirationCallback(&client, tokenWillExpire, freeNothing, NULL);
    isLoaded = YES;
    return YES;
}

+ (void)logIn {
    if (YTMUOfflineMode.isOffline) lastError = LOC(@"NO_CONNECTION");
    if (YTMUOfflineMode.isOffline || ![self loadSDK]) {
        [self didChange];
        return;
    }
    // Nothing comes back if the page in the Discord app was just left, so it can be started again
    BOOL wasLoggingIn = isLoggingIn;
    loginNumber++;
    isLoggingIn = YES;
    lastError = nil;
    if (wasLoggingIn) sdk.Client_AbortAuthorize(&client);

    YTMUDiscordObject codeVerifier = {0}, challenge = {0}, arguments = {0};
    YTMUDiscordString verifierText = {0}, scopes = {0};
    sdk.Client_CreateAuthorizationCodeVerifier(&client, &codeVerifier);
    sdk.AuthorizationCodeVerifier_Challenge(&codeVerifier, &challenge);
    sdk.AuthorizationCodeVerifier_Verifier(&codeVerifier, &verifierText);
    verifier = takeString(verifierText);
    sdk.Client_GetDefaultPresenceScopes(&scopes);
    NSString *scopesText = takeString(scopes);

    sdk.AuthorizationArgs_Init(&arguments);
    sdk.AuthorizationArgs_SetClientId(&arguments, kApplicationID);
    sdk.AuthorizationArgs_SetScopes(&arguments, sdkString(scopesText));
    sdk.AuthorizationArgs_SetCodeChallenge(&arguments, &challenge);
    sdk.Client_Authorize(&client, &arguments, didAuthorize, freeNothing, (void *)loginNumber);

    sdk.AuthorizationArgs_Drop(&arguments);
    sdk.AuthorizationCodeChallenge_Drop(&challenge);
    sdk.AuthorizationCodeVerifier_Drop(&codeVerifier);
    [self updateTimer];
    [self didChange];
}

+ (void)logOut {
    NSString *refreshToken = self.isLoggedIn ? tokens[@"refresh"] : nil;
    loginNumber++;
    isRefreshing = NO;
    [self disconnect];
    setTokens(nil);
    lastError = nil;
    if (refreshToken && !YTMUOfflineMode.isOffline && [self loadSDK]) {
        runUntil = now() + 15;
        sdk.Client_RevokeToken(&client, kApplicationID, sdkString(refreshToken), didRevoke, freeNothing, NULL);
    }
    self.isOn = NO;
}

#pragma mark - Connection

+ (void)connect {
    if (![self loadSDK]) {
        nextAttempt = INFINITY;
        [self didChange];
        return;
    }
    if (isRefreshing || sdk.Client_GetStatus(&client) != YTMUDiscordConnectionDisconnected) return;
    isActive = YES;
    connectionNumber++;
    if ([tokens[@"expires"] doubleValue] - now() < kRefreshMargin) {
        [self refreshTokens];
    } else {
        [self connectWithTokens];
    }
    [self didChange];
}

+ (void)connectWithTokens {
    sdk.Client_UpdateToken(&client, YTMUDiscordTokenBearer, sdkString(tokens[@"access"]), didUpdateToken, freeNothing, (void *)connectionNumber);
}

+ (void)refreshTokens {
    if (isRefreshing) return;
    isRefreshing = YES;
    sdk.Client_RefreshToken(&client, kApplicationID, sdkString(tokens[@"refresh"]), didRefreshToken, freeNothing, (void *)loginNumber);
}

+ (void)disconnect {
    if (!isActive) return;
    isActive = isReady = NO;
    connectionNumber++;
    shownSong = nil;
    if (sdk.Client_GetStatus(&client) != YTMUDiscordConnectionDisconnected) sdk.Client_Disconnect(&client);
    [self didChange];
}

+ (void)failWithError:(NSString *)error {
    [self disconnect];
    lastError = error;
    nextAttempt = now() + retryDelay;
    retryDelay = MIN(retryDelay * 2, kLastRetryDelay);
    [self didChange];
}

#pragma mark - Activity

+ (YTMUDiscordSong *)songWithTitle:(NSString *)title artist:(NSString *)artist cover:(NSString *)coverURL time:(NSTimeInterval)time duration:(NSTimeInterval)duration {
    if (title.length == 0) return nil;
    YTMUDiscordSong *song = [[YTMUDiscordSong alloc] init];
    song.title = title;
    song.artist = artist ?: @"";
    song.coverURL = [coverURL hasPrefix:@"https://"] && coverURL.length <= kMaxURLLength ? coverURL : nil;
    song.start = now() - time;
    song.duration = isfinite(duration) && duration > 0 ? duration : 0;
    return song;
}

// 16:9 without black bars. Discord cuts out the middle, which is the cover of a song.
+ (NSString *)coverURLOfSong:(YTMUOfflineSong *)song {
    static NSString *name, *url;
    if (![name isEqualToString:song.name]) {
        name = song.name;
        NSString *videoID = [YTMUAutoDownloader videoIDForName:name];
        url = videoID ? [NSString stringWithFormat:@"https://i.ytimg.com/vi/%@/mqdefault.jpg", videoID] : nil;
    }
    return url;
}

// nil if nothing plays
+ (YTMUDiscordSong *)currentSong {
    YTMUOfflinePlayer *player = [YTMUOfflinePlayer sharedInstance];
    if (player.isActive) {
        YTMUOfflineSong *song = player.isPlaying ? player.currentSong : nil;
        return song ? [self songWithTitle:song.title artist:song.artist cover:[self coverURLOfSong:song] time:player.currentTime duration:player.duration] : nil;
    }

    __block YTMUDiscordSong *result;
    [[YTMUAutoDownloader sharedInstance] getPlayingSong:^(NSString *title, NSString *artist, NSString *coverURL, NSTimeInterval time, NSTimeInterval duration) {
        result = [self songWithTitle:title artist:artist cover:coverURL time:time duration:duration];
    }];
    return result;
}

+ (void)update {
    YTMUDiscordSong *song = self.isOn && self.isLoggedIn && !YTMUOfflineMode.isOffline ? [self currentSong] : nil;
    if (song) lastPlayed = now();
    NSTimeInterval pause = now() - lastPlayed;

    if (!self.isOn || !self.isLoggedIn || YTMUOfflineMode.isOffline || pause > kDisconnectDelay) {
        [self disconnect];
    } else if (!isActive) {
        if (song && now() >= nextAttempt) [self connect];
    } else if (isReady && !song && pause > kPauseDelay && shownSong) {
        shownSong = nil;
        sdk.Client_ClearRichPresence(&client);
    } else if (isReady && song && ![song looksLike:shownSong] && now() - lastUpdate >= kUpdateInterval) {
        lastUpdate = now();
        shownSong = song;
        [self showSong:song];
    }
    [self updateBackgroundTask:!song];
}

// iOS stops the app soon after the music, but the activity has to be removed before
+ (void)updateBackgroundTask:(BOOL)isPaused {
    BOOL isNeeded = isPaused && isLoaded && sdk.Client_GetStatus(&client) != YTMUDiscordConnectionDisconnected;
    if (isNeeded == (backgroundTask != 0)) return;
    if (isNeeded) {
        backgroundTask = [[UIApplication sharedApplication] beginBackgroundTaskWithExpirationHandler:^{
            [self endBackgroundTask];
        }];
    } else {
        [self endBackgroundTask];
    }
}

+ (void)endBackgroundTask {
    if (backgroundTask == 0) return;
    [[UIApplication sharedApplication] endBackgroundTask:backgroundTask];
    backgroundTask = 0;
}

+ (void)showSong:(YTMUDiscordSong *)song {
    NSString *title = activityText(song.title), *artist = activityText(song.artist);
    YTMUDiscordString titleText = sdkString(title), artistText = sdkString(artist);
    int display = YTMUDiscordDisplayDetails; // The title behind "Listening to" in the list of friends

    YTMUDiscordObject activity = {0}, assets = {0}, timestamps = {0};
    sdk.Activity_Init(&activity);
    sdk.ActivityAssets_Init(&assets);
    sdk.ActivityTimestamps_Init(&timestamps);

    sdk.Activity_SetName(&activity, sdkString(@"YouTube Music"));
    sdk.Activity_SetType(&activity, YTMUDiscordActivityListening);
    sdk.Activity_SetStatusDisplayType(&activity, &display);
    sdk.Activity_SetDetails(&activity, &titleText);
    if (artist.length > 0) sdk.Activity_SetState(&activity, &artistText);

    if (song.coverURL) {
        YTMUDiscordString cover = sdkString(song.coverURL);
        sdk.ActivityAssets_SetLargeImage(&assets, &cover);
        sdk.Activity_SetAssets(&activity, &assets);
    }

    // Milliseconds. With both of them, Discord shows a progress bar.
    sdk.ActivityTimestamps_SetStart(&timestamps, (uint64_t)(song.start * 1000));
    if (song.duration > 0) sdk.ActivityTimestamps_SetEnd(&timestamps, (uint64_t)((song.start + song.duration) * 1000));
    sdk.Activity_SetTimestamps(&activity, &timestamps);

    sdk.Client_UpdateRichPresence(&client, &activity, didUpdateActivity, freeNothing, NULL);
    sdk.ActivityTimestamps_Drop(&timestamps);
    sdk.ActivityAssets_Drop(&assets);
    sdk.Activity_Drop(&activity);
}

@end
