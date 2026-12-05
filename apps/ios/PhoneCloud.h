// =====================================================================
//  BYTE FORCE - PhoneCloud.h: declares the iPhone online-account bridge
//
//  What it is for:
//    Says that BFPhoneBridge exists and what it offers, so App.mm can use it.
//    The real code is in PhoneCloud.mm.
//
//  AI assistance: parts of this file were written with the help of an AI assistant
//  (Claude, by Anthropic). Our team reviewed it and can explain it.
// =====================================================================

#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>
@interface BFPhoneBridge : NSObject <WKScriptMessageHandlerWithReply>
@property(nonatomic,weak) WKWebView *webView;
- (void)handleRecoveryURL:(NSURL *)url;
@end
