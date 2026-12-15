#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// App-facing Dropbox OAuth redirect handler.
///
/// The Runner scene delegate must not import ObjectiveDropboxOfficial directly.
/// This bridge keeps that SDK inside the plugin module.
@interface DropboxOAuthBridge : NSObject

/// Forwards a `db-*` redirect to `DBClientsManager` and logs the auth result.
/// Returns the value from `handleRedirectURL:completion:`.
+ (BOOL)handleRedirectURL:(NSURL *)url;

@end

NS_ASSUME_NONNULL_END
