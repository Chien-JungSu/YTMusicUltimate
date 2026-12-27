#import <Foundation/Foundation.h>

// The few functions of the Discord Social SDK that YTMUDiscord uses. The SDK is not part of this tweak and
// may not be published with it: whoever builds the IPA can add it, see Discord/add.sh. It is only looked
// for once it is needed, so everything else works the same without it.

typedef struct {
    void *opaque;
} YTMUDiscordObject;

typedef struct {
    uint8_t *ptr;
    size_t size;
} YTMUDiscordString;

typedef NS_ENUM(int, YTMUDiscordConnection) {
    YTMUDiscordConnectionDisconnected = 0,
    YTMUDiscordConnectionReady = 3
};

enum {
    YTMUDiscordActivityListening = 2,
    YTMUDiscordDisplayDetails = 2,
    YTMUDiscordTokenBearer = 1
};

typedef void (*YTMUDiscordFree)(void *data);
typedef void (*YTMUDiscordResultCallback)(YTMUDiscordObject *result, void *data);
typedef void (*YTMUDiscordCodeCallback)(YTMUDiscordObject *result, YTMUDiscordString code, YTMUDiscordString redirect, void *data);
typedef void (*YTMUDiscordTokenCallback)(YTMUDiscordObject *result, YTMUDiscordString access, YTMUDiscordString refresh, int type, int32_t expiresIn, YTMUDiscordString scopes, void *data);
typedef void (*YTMUDiscordStatusCallback)(int status, int error, int32_t detail, void *data);

// Name without "Discord_", result, parameters
#define YTMU_DISCORD_FUNCTIONS(X) \
    X(Free, void, (void *)) \
    X(RunCallbacks, void, (void)) \
    X(ClientResult_Drop, void, (YTMUDiscordObject *)) \
    X(ClientResult_Successful, bool, (YTMUDiscordObject *)) \
    X(ClientResult_Status, int, (YTMUDiscordObject *)) \
    X(ClientResult_ToString, void, (YTMUDiscordObject *, YTMUDiscordString *)) \
    X(AuthorizationCodeVerifier_Drop, void, (YTMUDiscordObject *)) \
    X(AuthorizationCodeVerifier_Challenge, void, (YTMUDiscordObject *, YTMUDiscordObject *)) \
    X(AuthorizationCodeVerifier_Verifier, void, (YTMUDiscordObject *, YTMUDiscordString *)) \
    X(AuthorizationCodeChallenge_Drop, void, (YTMUDiscordObject *)) \
    X(AuthorizationArgs_Init, void, (YTMUDiscordObject *)) \
    X(AuthorizationArgs_Drop, void, (YTMUDiscordObject *)) \
    X(AuthorizationArgs_SetClientId, void, (YTMUDiscordObject *, uint64_t)) \
    X(AuthorizationArgs_SetScopes, void, (YTMUDiscordObject *, YTMUDiscordString)) \
    X(AuthorizationArgs_SetCodeChallenge, void, (YTMUDiscordObject *, YTMUDiscordObject *)) \
    X(Activity_Init, void, (YTMUDiscordObject *)) \
    X(Activity_Drop, void, (YTMUDiscordObject *)) \
    X(Activity_SetName, void, (YTMUDiscordObject *, YTMUDiscordString)) \
    X(Activity_SetType, void, (YTMUDiscordObject *, int)) \
    X(Activity_SetStatusDisplayType, void, (YTMUDiscordObject *, int *)) \
    X(Activity_SetDetails, void, (YTMUDiscordObject *, YTMUDiscordString *)) \
    X(Activity_SetState, void, (YTMUDiscordObject *, YTMUDiscordString *)) \
    X(Activity_SetAssets, void, (YTMUDiscordObject *, YTMUDiscordObject *)) \
    X(Activity_SetTimestamps, void, (YTMUDiscordObject *, YTMUDiscordObject *)) \
    X(ActivityAssets_Init, void, (YTMUDiscordObject *)) \
    X(ActivityAssets_Drop, void, (YTMUDiscordObject *)) \
    X(ActivityAssets_SetLargeImage, void, (YTMUDiscordObject *, YTMUDiscordString *)) \
    X(ActivityTimestamps_Init, void, (YTMUDiscordObject *)) \
    X(ActivityTimestamps_Drop, void, (YTMUDiscordObject *)) \
    X(ActivityTimestamps_SetStart, void, (YTMUDiscordObject *, uint64_t)) \
    X(ActivityTimestamps_SetEnd, void, (YTMUDiscordObject *, uint64_t)) \
    X(Client_Init, void, (YTMUDiscordObject *)) \
    X(Client_SetEngineManagedAudioSession, void, (YTMUDiscordObject *, bool)) \
    X(Client_SetStatusChangedCallback, void, (YTMUDiscordObject *, YTMUDiscordStatusCallback, YTMUDiscordFree, void *)) \
    X(Client_SetTokenExpirationCallback, void, (YTMUDiscordObject *, void (*)(void *), YTMUDiscordFree, void *)) \
    X(Client_GetDefaultPresenceScopes, void, (YTMUDiscordString *)) \
    X(Client_CreateAuthorizationCodeVerifier, void, (YTMUDiscordObject *, YTMUDiscordObject *)) \
    X(Client_Authorize, void, (YTMUDiscordObject *, YTMUDiscordObject *, YTMUDiscordCodeCallback, YTMUDiscordFree, void *)) \
    X(Client_AbortAuthorize, void, (YTMUDiscordObject *)) \
    X(Client_GetToken, void, (YTMUDiscordObject *, uint64_t, YTMUDiscordString, YTMUDiscordString, YTMUDiscordString, YTMUDiscordTokenCallback, YTMUDiscordFree, void *)) \
    X(Client_RefreshToken, void, (YTMUDiscordObject *, uint64_t, YTMUDiscordString, YTMUDiscordTokenCallback, YTMUDiscordFree, void *)) \
    X(Client_RevokeToken, void, (YTMUDiscordObject *, uint64_t, YTMUDiscordString, YTMUDiscordResultCallback, YTMUDiscordFree, void *)) \
    X(Client_UpdateToken, void, (YTMUDiscordObject *, int, YTMUDiscordString, YTMUDiscordResultCallback, YTMUDiscordFree, void *)) \
    X(Client_Connect, void, (YTMUDiscordObject *)) \
    X(Client_Disconnect, void, (YTMUDiscordObject *)) \
    X(Client_GetStatus, int, (YTMUDiscordObject *)) \
    X(Client_UpdateRichPresence, void, (YTMUDiscordObject *, YTMUDiscordObject *, YTMUDiscordResultCallback, YTMUDiscordFree, void *)) \
    X(Client_ClearRichPresence, void, (YTMUDiscordObject *))

typedef struct {
#define X(name, result, parameters) result (*name) parameters;
    YTMU_DISCORD_FUNCTIONS(X)
#undef X
} YTMUDiscordSDK;
