// =====================================================================
//  BYTE FORCE - App.mm (Objective-C++): starts the iPhone app
//
//  What it is for:
//    - Opens the app window and shows phone.html (the screen) inside a WebView.
//    - BFBridge: when the screen asks for data, it calls our C++ engine
//      (Core.cpp) and sends the answer back to the screen.
//    - Only local pages are allowed to open inside the app (safety).
//    Objective-C++ (.mm) can use Apple's iPhone code AND our C++ code.
//
//  AI assistance: parts of this file were written with the help of an AI assistant
//  (Claude, by Anthropic). Our team reviewed it and can explain it.
// =====================================================================

#import <Foundation/Foundation.h>
#import <WebKit/WebKit.h>
#import <TargetConditionals.h>
#import "Core.h"
#if TARGET_OS_OSX
#import <Cocoa/Cocoa.h>
#else
#import <UIKit/UIKit.h>
#import "PhoneCloud.h"
#endif



static NSString *JSONString(char *value) {
    if (!value) return @"{\"error\":\"Engine failed\"}";
    NSString *result = [NSString stringWithUTF8String:value];
    BFFree(value);
    return result ?: @"{\"error\":\"Invalid text encoding\"}";
}

@interface BFBridge : NSObject <WKScriptMessageHandlerWithReply>
@property(nonatomic,copy) NSString *startupError;
@end
@implementation BFBridge
- (instancetype)init {
    self = [super init];
    if (self) {
        NSError *error = nil;
        NSURL *support = [[NSFileManager defaultManager] URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:&error];
        NSURL *folder = [support URLByAppendingPathComponent:@"Byte Force" isDirectory:YES];
        if (!support || ![[NSFileManager defaultManager] createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&error]) {
            self.startupError = @"Cannot create app storage. Your original records have not been changed.";
            return self;
        }
        NSURL *target = [folder URLByAppendingPathComponent:@"byte_force_data.txt"];
#if TARGET_OS_OSX
        // One-time, non-destructive migration. Never write to the old website folder.
        NSURL *desktop = [[[NSFileManager defaultManager] URLsForDirectory:NSDesktopDirectory inDomains:NSUserDomainMask] firstObject];
        NSURL *legacy = [desktop URLByAppendingPathComponent:@"Byte Force/byte_force_data.txt"];
        if (![[NSFileManager defaultManager] fileExistsAtPath:target.path] && [[NSFileManager defaultManager] fileExistsAtPath:legacy.path]) {
            if (![[NSFileManager defaultManager] copyItemAtURL:legacy toURL:target error:&error]) {
                self.startupError = @"Could not copy your existing expenses into app storage. The original file is unchanged. Allow Desktop access and reopen the app.";
                return self;
            }
        }
#endif
        NSString *initial = JSONString(BFInitialize(target.path.UTF8String));
        NSDictionary *result = [NSJSONSerialization JSONObjectWithData:[initial dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if (result[@"error"]) self.startupError = result[@"error"];
    }
    return self;
}
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message replyHandler:(void (^)(id _Nullable, NSString * _Nullable))replyHandler {
    NSURL *url = message.frameInfo.request.URL;
    NSString *resourcePath = NSBundle.mainBundle.resourcePath;
    BOOL local = url.isFileURL && [url.path.stringByStandardizingPath hasPrefix:[resourcePath stringByAppendingString:@"/"]];
    if (!message.frameInfo.isMainFrame || !local || ![message.body isKindOfClass:NSDictionary.class]) {
        replyHandler(nil, @"Untrusted request"); return;
    }
    if (self.startupError) { replyHandler(nil, self.startupError); return; }
    NSDictionary *body = message.body;
    NSString *op = body[@"op"], *payload = body[@"payload"];
    if (![op isKindOfClass:NSString.class] || ![payload isKindOfClass:NSString.class] || payload.length > 20000 || (! [op isEqualToString:@"state"] && ![op isEqualToString:@"update"])) {
        replyHandler(nil, @"Invalid request"); return;
    }
    replyHandler(JSONString(BFRequest(op.UTF8String, payload.UTF8String)), nil);
}
@end

static WKWebView *CreateWebView(id<WKScriptMessageHandlerWithReply> bridge) {
    WKWebViewConfiguration *config = [[WKWebViewConfiguration alloc] init];
    [config.userContentController addScriptMessageHandlerWithReply:bridge contentWorld:WKContentWorld.pageWorld name:@"byteforce"];
    NSString *script = @"(()=>{const native=window.webkit.messageHandlers.byteforce;window.fetch=async(input,options={})=>{const path=String(input);let op;if(path==='/api/state')op='state';else if(path==='/api/update'&&options.method==='POST')op='update';else if(path.startsWith('/auth/'))op=path.slice(6);else throw Error('Network disabled');let payload=options.body?String(options.body):'';if(op==='update'&&typeof window.phoneVersion!=='undefined'){const p=new URLSearchParams(payload);p.set('version',String(window.phoneVersion));payload=String(p);}const raw=await native.postMessage({op,payload});const value=typeof raw==='string'?JSON.parse(raw):raw;return {ok:!value.error,status:value.error?400:200,json:async()=>value,text:async()=>JSON.stringify(value)};};})();";
    [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:script injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES]];
    return [[WKWebView alloc] initWithFrame:CGRectZero configuration:config];
}

#if TARGET_OS_OSX
@interface BFAppDelegate : NSObject <NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate>
@property(nonatomic,strong) NSWindow *window;
@property(nonatomic,strong) WKWebView *webView;
@property(nonatomic,strong) BFBridge *bridge;
@end
@implementation BFAppDelegate
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    self.bridge = [[BFBridge alloc] init];
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1180,820) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"Byte Force";
    self.window.minSize = NSMakeSize(460,620);
    self.window.backgroundColor = [NSColor colorWithRed:.035 green:.043 blue:.071 alpha:1];
    self.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    self.window.releasedWhenClosed = NO;
    self.webView = CreateWebView(self.bridge);
    self.webView.navigationDelegate = self;
    self.webView.UIDelegate = self;
    self.window.contentView = self.webView;
    [self.window center]; [self.window makeKeyAndOrderFront:nil];
    NSURL *page = [NSBundle.mainBundle URLForResource:@"index" withExtension:@"html"];
    if (page) [self.webView loadFileURL:page allowingReadAccessToURL:page.URLByDeletingLastPathComponent];
    [NSApp activateIgnoringOtherApps:YES];
    if (self.bridge.startupError) { NSAlert *alert=[[NSAlert alloc]init];alert.messageText=@"Byte Force — saved data needs attention";alert.informativeText=self.bridge.startupError;[alert runModal]; }
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {return YES;}
- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))handler {
    handler(action.request.URL.isFileURL ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
- (void)webView:(WKWebView *)webView runJavaScriptConfirmPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(BOOL))completion {
    NSAlert *alert=[[NSAlert alloc]init];alert.messageText=@"Byte Force";alert.informativeText=message;
    [alert addButtonWithTitle:@"OK"];[alert addButtonWithTitle:@"Cancel / Отмена / Bekor qilish"];
    completion([alert runModal]==NSAlertFirstButtonReturn);
}
@end
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *application = NSApplication.sharedApplication;
        [application setActivationPolicy:NSApplicationActivationPolicyRegular];
        NSMenu *menu=[[NSMenu alloc]init];NSMenuItem *appItem=[[NSMenuItem alloc]init];[menu addItem:appItem];
        NSMenu *appMenu=[[NSMenu alloc]init];[appMenu addItemWithTitle:@"Quit Byte Force" action:@selector(terminate:) keyEquivalent:@"q"];appItem.submenu=appMenu;
        NSMenuItem *editItem=[[NSMenuItem alloc]init];[menu addItem:editItem];NSMenu *edit=[[NSMenu alloc]initWithTitle:@"Edit"];
        [edit addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
        [edit addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
        [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
        [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
        [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];editItem.submenu=edit;application.mainMenu=menu;
        BFAppDelegate *delegate=[[BFAppDelegate alloc]init];application.delegate=delegate;[application run];
    } return 0;
}
#else
@interface BFViewController : UIViewController <WKNavigationDelegate,WKUIDelegate>
@property(nonatomic,strong) BFPhoneBridge *bridge;
@property(nonatomic,strong) WKWebView *webView;
@end
@implementation BFViewController
- (void)viewDidLoad {
    [super viewDidLoad];self.overrideUserInterfaceStyle=UIUserInterfaceStyleDark;
    self.bridge=[[BFPhoneBridge alloc]init];self.webView=CreateWebView(self.bridge);self.bridge.webView=self.webView;
    self.webView.navigationDelegate=self;self.webView.UIDelegate=self;
    self.webView.translatesAutoresizingMaskIntoConstraints=NO;
    self.view.backgroundColor=[UIColor colorWithRed:.035 green:.043 blue:.071 alpha:1];
    self.webView.opaque=NO;self.webView.backgroundColor=self.view.backgroundColor;
    self.webView.scrollView.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentAutomatic;
    [self.view addSubview:self.webView];
    [NSLayoutConstraint activateConstraints:@[[self.webView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],[self.webView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],[self.webView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],[self.webView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]]];
    NSURL *page=[NSBundle.mainBundle URLForResource:@"phone" withExtension:@"html"];
    if(page)[self.webView loadFileURL:page allowingReadAccessToURL:page.URLByDeletingLastPathComponent];
}

- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))handler {handler(action.request.URL.isFileURL?WKNavigationActionPolicyAllow:WKNavigationActionPolicyCancel);}
- (void)webView:(WKWebView *)webView runJavaScriptConfirmPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(BOOL))completion {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Byte Force" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a){completion(YES);}]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel / Отмена / Bekor qilish" style:UIAlertActionStyleCancel handler:^(UIAlertAction *a){completion(NO);}]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end
@interface BFAppDelegate : UIResponder <UIApplicationDelegate>
@property(nonatomic,strong) UIWindow *window;
@property(nonatomic,strong) BFViewController *controller;
@end
@implementation BFAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window=[[UIWindow alloc]initWithFrame:UIScreen.mainScreen.bounds];self.controller=[[BFViewController alloc]init];self.window.rootViewController=self.controller;[self.window makeKeyAndVisible];return YES;
}
- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey,id> *)options {[self.controller loadViewIfNeeded];[self.controller.bridge handleRecoveryURL:url];return [url.scheme isEqual:@"byteforce-auth"];}
@end
int main(int argc,char *argv[]) { @autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass(BFAppDelegate.class));} }
#endif
