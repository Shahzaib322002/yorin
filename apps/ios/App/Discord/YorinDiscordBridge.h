#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A thin Objective-C face on the Discord Social SDK (docs/discord-presence.md). The SDK is proprietary, never in the
/// repo: this file always compiles, and `YorinDiscordBridge.mm` is empty unless the build links the SDK
/// (YORIN_DISCORD, scripts/discord-sdk.sh). Swift only touches it under `#if YORIN_DISCORD`.
/// Every method runs on the main thread; callbacks arrive on it from `runCallbacks`.
@interface YorinDiscordBridge : NSObject

- (instancetype)initWithApplicationID:(uint64_t)applicationID NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// Pumps the SDK's callbacks; call it on a timer while the bridge is in use.
+ (void)runCallbacks;

/// OAuth2 with PKCE: opens the browser sheet (the SDK's own), then exchanges the code as a public client.
/// `error` is nil on success; `cancelled` is YES when the person closed the sheet.
- (void)authorizeWithCompletion:(void (^)(NSString *_Nullable accessToken,
                                          NSString *_Nullable refreshToken,
                                          NSInteger expiresIn,
                                          BOOL cancelled,
                                          NSString *_Nullable error))completion;

- (void)refreshToken:(NSString *)refreshToken
          completion:(void (^)(NSString *_Nullable accessToken,
                               NSString *_Nullable refreshToken,
                               NSInteger expiresIn,
                               NSString *_Nullable error))completion;

/// Hands the SDK the access token and connects. `userName` is the Discord display name once connected.
- (void)connectWithAccessToken:(NSString *)accessToken
                    completion:(void (^)(BOOL connected, NSString *_Nullable userName, NSString *_Nullable error))completion;

- (void)disconnect;

/// Called when the SDK says the access token is about to expire.
@property (nonatomic, copy, nullable) void (^onTokenExpiring)(void);
/// Called when the connection drops (not on `disconnect`).
@property (nonatomic, copy, nullable) void (^onDisconnected)(NSString *_Nullable error);

/// Sets the profile's activity. Times are milliseconds since the epoch (0: none). `type` 0 Playing, 3 Watching.
/// `retryAfter` (seconds) is set when Discord rate limited the update.
- (void)updateActivityType:(NSInteger)type
                   details:(NSString *)details
                     state:(nullable NSString *)state
                   startMs:(uint64_t)startMs
                     endMs:(uint64_t)endMs
                largeImage:(NSString *)largeImage
                 largeText:(NSString *)largeText
                smallImage:(NSString *)smallImage
                 smallText:(NSString *)smallText
              buttonLabels:(NSArray<NSString *> *)buttonLabels
                buttonURLs:(NSArray<NSString *> *)buttonURLs
                completion:(void (^)(BOOL ok, double retryAfter))completion;

- (void)clearActivity;

@end

NS_ASSUME_NONNULL_END
