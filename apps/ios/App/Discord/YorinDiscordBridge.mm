#import "YorinDiscordBridge.h"

// Compiled only when the build links the Discord Social SDK (scripts/discord-sdk.sh sets YORIN_DISCORD). The SDK is
// never committed; without it this file is empty and the feature is compiled out.
#if YORIN_DISCORD

#include <memory>
#include <optional>
#include <string>

// The wrapper is header-only: this one translation unit holds its implementation.
#define DISCORDPP_IMPLEMENTATION
#import <discord_partner_sdk/discordpp.h>

static std::string ToStd(NSString *s) { return s ? std::string(s.UTF8String) : std::string(); }
static NSString *ToNS(const std::string &s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }

@implementation YorinDiscordBridge {
    std::shared_ptr<discordpp::Client> _client;
    uint64_t _applicationID;
    std::string _verifier;
}

- (instancetype)initWithApplicationID:(uint64_t)applicationID {
    self = [super init];
    if (self) {
        _applicationID = applicationID;
        _client = std::make_shared<discordpp::Client>();
        _client->SetApplicationId(applicationID);
    }
    return self;
}

+ (void)runCallbacks {
    discordpp::RunCallbacks();
}

- (void)authorizeWithCompletion:(void (^)(NSString *, NSString *, NSInteger, BOOL, NSString *))completion {
    auto client = _client;
    uint64_t appID = _applicationID;
    auto verifier = client->CreateAuthorizationCodeVerifier();
    discordpp::AuthorizationArgs args{};
    args.SetClientId(appID);
    // Presence only: no chat, voice or friends.
    args.SetScopes(discordpp::Client::GetDefaultPresenceScopes());
    args.SetCodeChallenge(verifier.Challenge());
    std::string codeVerifier = verifier.Verifier();
    client->Authorize(args, [client, appID, codeVerifier, completion](discordpp::ClientResult result,
                                                                    std::string code,
                                                                    std::string redirectUri) {
        if (!result.Successful()) {
            std::string e = result.Error();
            BOOL cancelled = e.find("cancel") != std::string::npos || e.find("Cancel") != std::string::npos
                || e.find("abort") != std::string::npos;
            completion(nil, nil, 0, cancelled, ToNS(e));
            return;
        }
        client->GetToken(appID, code, codeVerifier, redirectUri,
                         [completion](discordpp::ClientResult r, std::string access, std::string refresh,
                                      discordpp::AuthorizationTokenType, int32_t expiresIn, std::string) {
                             if (!r.Successful()) {
                                 completion(nil, nil, 0, NO, ToNS(r.Error()));
                                 return;
                             }
                             completion(ToNS(access), ToNS(refresh), expiresIn, NO, nil);
                         });
    });
}

- (void)refreshToken:(NSString *)refreshToken
          completion:(void (^)(NSString *, NSString *, NSInteger, NSString *))completion {
    _client->RefreshToken(_applicationID, ToStd(refreshToken),
                          [completion](discordpp::ClientResult r, std::string access, std::string refresh,
                                       discordpp::AuthorizationTokenType, int32_t expiresIn, std::string) {
                              if (!r.Successful()) {
                                  completion(nil, nil, 0, ToNS(r.Error()));
                                  return;
                              }
                              completion(ToNS(access), ToNS(refresh), expiresIn, nil);
                          });
}

- (void)connectWithAccessToken:(NSString *)accessToken
                    completion:(void (^)(BOOL, NSString *, NSString *))completion {
    auto client = _client;
    __weak YorinDiscordBridge *weakSelf = self;
    client->SetTokenExpirationCallback([weakSelf]() {
        void (^cb)(void) = weakSelf.onTokenExpiring;
        if (cb) cb();
    });
    // The completion fires once: on the first Ready, or the first failure.
    auto fired = std::make_shared<bool>(false);
    client->SetStatusChangedCallback([weakSelf, client, completion, fired](discordpp::Client::Status status,
                                                                          discordpp::Client::Error error,
                                                                          int32_t detail) {
        if (status == discordpp::Client::Status::Ready) {
            if (!*fired) {
                *fired = true;
                auto user = client->GetCurrentUserV2();
                completion(YES, user ? ToNS(user->DisplayName()) : nil, nil);
            }
        } else if (status == discordpp::Client::Status::Disconnected) {
            NSString *message = error == discordpp::Client::Error::None
                ? nil
                : ToNS(discordpp::Client::ErrorToString(error)) ?: @"disconnected";
            if (!*fired) {
                *fired = true;
                completion(NO, nil, message ?: @"disconnected");
            } else {
                void (^cb)(NSString *) = weakSelf.onDisconnected;
                if (cb) cb(message);
            }
        }
    });
    client->UpdateToken(discordpp::AuthorizationTokenType::Bearer, ToStd(accessToken),
                        [client, completion, fired](discordpp::ClientResult r) {
                            if (!r.Successful()) {
                                if (!*fired) {
                                    *fired = true;
                                    completion(NO, nil, ToNS(r.Error()));
                                }
                                return;
                            }
                            client->Connect();
                        });
}

- (void)disconnect {
    _client->SetStatusChangedCallback(nullptr);
    _client->Disconnect();
}

- (void)updateActivityType:(NSInteger)type
                   details:(NSString *)details
                     state:(NSString *)state
                   startMs:(uint64_t)startMs
                     endMs:(uint64_t)endMs
                largeImage:(NSString *)largeImage
                 largeText:(NSString *)largeText
                smallImage:(NSString *)smallImage
                 smallText:(NSString *)smallText
              buttonLabels:(NSArray<NSString *> *)buttonLabels
                buttonURLs:(NSArray<NSString *> *)buttonURLs
                completion:(void (^)(BOOL, double))completion {
    discordpp::Activity activity;
    activity.SetType(static_cast<discordpp::ActivityTypes>(type));
    activity.SetDetails(ToStd(details));
    if (state) activity.SetState(ToStd(state));
    discordpp::ActivityAssets assets;
    assets.SetLargeImage(ToStd(largeImage));
    assets.SetLargeText(ToStd(largeText));
    assets.SetSmallImage(ToStd(smallImage));
    assets.SetSmallText(ToStd(smallText));
    activity.SetAssets(assets);
    if (startMs > 0) {
        discordpp::ActivityTimestamps stamps;
        stamps.SetStart(startMs);
        if (endMs > 0) stamps.SetEnd(endMs);
        activity.SetTimestamps(stamps);
    }
    for (NSUInteger i = 0; i < buttonLabels.count && i < buttonURLs.count && i < 2; i++) {
        discordpp::ActivityButton button;
        button.SetLabel(ToStd(buttonLabels[i]));
        button.SetUrl(ToStd(buttonURLs[i]));
        activity.AddButton(button);
    }
    _client->UpdateRichPresence(activity, [completion](discordpp::ClientResult r) {
        completion(r.Successful(), r.Successful() ? 0 : (double)r.RetryAfter());
    });
}

- (void)clearActivity {
    _client->ClearRichPresence();
}

@end

#endif
