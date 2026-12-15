#import "DropboxOAuthBridge.h"

#import <ObjectiveDropboxOfficial/ObjectiveDropboxOfficial.h>

@implementation DropboxOAuthBridge

+ (BOOL)handleRedirectURL:(NSURL *)url {
  return [DBClientsManager handleRedirectURL:url
                                  completion:^(DBOAuthResult *_Nullable authResult) {
                                    if (authResult == nil) {
                                      return;
                                    }
                                    if ([authResult isSuccess]) {
                                      NSLog(@"dropbox auth success");
                                    } else if ([authResult isCancel]) {
                                      NSLog(@"dropbox auth cancel");
                                    } else if ([authResult isError]) {
                                      NSLog(@"dropbox auth error %@", authResult.errorDescription);
                                    }
                                  }];
}

@end
