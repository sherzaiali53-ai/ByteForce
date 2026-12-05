// =====================================================================
//  BYTE FORCE - PhoneCloud.mm (Objective-C++): online accounts on iPhone
//
//  What it is for:
//    - Sign up, sign in, password reset and two-step code (Supabase online database).
//    - Saves the sign-in safely in the iPhone Keychain (never in plain text).
//    - Offline mode: changes are kept in a queue on the phone and sent
//      later when the internet is back, without saving anything twice.
//    Note: BFPublicKey is a PUBLIC key that is safe to be in the app;
//    the database rules (backend/*.sql) protect each user's data.
//
//  AI assistance: parts of this file were written with the help of an AI assistant
//  (Claude, by Anthropic). Our team reviewed it and can explain it.
// =====================================================================

#import <TargetConditionals.h>
#if !TARGET_OS_OSX
#import "PhoneCloud.h"
#import <UIKit/UIKit.h>
#import "Core.h"
#import <Security/Security.h>
#import <CommonCrypto/CommonDigest.h>
#include <sstream>
#include <iomanip>

static NSString *const BFBase=@"https://qrvqherzmsrncrxydlib.supabase.co";
// Publishable client key, not a service-role key. RLS and authenticated RPCs enforce access.
static NSString *const BFPublicKey=@"sb_publishable_DRrjVg28yMvOmnYeESyH3Q_ny689Ui3";
typedef void (^BFResult)(NSDictionary *,NSString *);
static NSDictionary *KeyRead(NSString *name){
 NSDictionary *q=@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,(__bridge id)kSecAttrService:@"com.byteforce.phone.auth",(__bridge id)kSecAttrAccount:name,(__bridge id)kSecReturnData:@YES,(__bridge id)kSecMatchLimit:(__bridge id)kSecMatchLimitOne};
 CFTypeRef out=NULL;if(SecItemCopyMatching((__bridge CFDictionaryRef)q,&out)!=errSecSuccess)return nil;
 NSData *d=CFBridgingRelease(out);return [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
}
static BOOL KeyWrite(NSString *name,NSDictionary *value){
 NSDictionary *q=@{(__bridge id)kSecClass:(__bridge id)kSecClassGenericPassword,(__bridge id)kSecAttrService:@"com.byteforce.phone.auth",(__bridge id)kSecAttrAccount:name};
 if(!value){OSStatus r=SecItemDelete((__bridge CFDictionaryRef)q);return r==errSecSuccess||r==errSecItemNotFound;}
 NSData *d=[NSJSONSerialization dataWithJSONObject:value options:0 error:nil];if(!d)return NO;
 NSDictionary *attrs=@{(__bridge id)kSecValueData:d,(__bridge id)kSecAttrAccessible:(__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly};
 OSStatus result=SecItemUpdate((__bridge CFDictionaryRef)q,(__bridge CFDictionaryRef)attrs);
 if(result==errSecItemNotFound){NSMutableDictionary *all=q.mutableCopy;[all addEntriesFromDictionary:attrs];result=SecItemAdd((__bridge CFDictionaryRef)all,NULL);}return result==errSecSuccess;
}
static NSDictionary *Parameters(NSString *payload){
 NSMutableDictionary *d=[NSMutableDictionary dictionary];for(NSString *part in [payload componentsSeparatedByString:@"&"]){NSRange r=[part rangeOfString:@"="];if(r.location==NSNotFound)continue;NSString *k=[[[part substringToIndex:r.location] stringByReplacingOccurrencesOfString:@"+" withString:@" "] stringByRemovingPercentEncoding];NSString *v=[[[part substringFromIndex:r.location+1] stringByReplacingOccurrencesOfString:@"+" withString:@" "] stringByRemovingPercentEncoding];if(k&&v)d[k]=v;}return d;
}
static NSDictionary *NativeRun(NSDictionary *state,NSString *payload);
static NSString *FormEncode(NSDictionary *p){
 NSCharacterSet *ok=[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];NSMutableArray *parts=[NSMutableArray array];
 for(NSString *k in p){id v=p[k];NSString *s=[v isKindOfClass:NSString.class]?v:[v description];[parts addObject:[NSString stringWithFormat:@"%@=%@",[k stringByAddingPercentEncodingWithAllowedCharacters:ok],[s stringByAddingPercentEncodingWithAllowedCharacters:ok]]];}
 return [parts componentsJoinedByString:@"&"];
}
// Two-step verification helpers.
static NSDictionary *JWTClaims(NSString *jwt){
 NSArray *parts=[jwt componentsSeparatedByString:@"."];if(parts.count<2)return nil;
 NSString *b=[[parts[1] stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];while(b.length%4)b=[b stringByAppendingString:@"="];
 NSData *d=[[NSData alloc]initWithBase64EncodedString:b options:0];id o=d?[NSJSONSerialization JSONObjectWithData:d options:0 error:nil]:nil;return [o isKindOfClass:NSDictionary.class]?o:nil;
}
static BOOL IsAAL2(NSString *jwt){return [JWTClaims(jwt)[@"aal"] isEqual:@"aal2"];}
static NSDictionary *VerifiedTOTP(NSDictionary *user){
 id factors=user[@"factors"];if(![factors isKindOfClass:NSArray.class])return nil;
 for(NSDictionary *f in factors)if([f isKindOfClass:NSDictionary.class]&&[f[@"factor_type"] isEqual:@"totp"]&&[f[@"status"] isEqual:@"verified"])return f;return nil;
}
static BOOL SafeId(id s){return [s isKindOfClass:NSString.class]&&[s length]>=10&&[s length]<=64&&[s rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF-"] invertedSet]].location==NSNotFound;}
static BOOL ValidCode(NSString *c){return c.length==6&&[c rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location==NSNotFound;}
// Amounts are stored in the currency's smallest unit. These currencies (and "none yet") use
// whole units; all others use cents. Must match ZERO_DEC in phone.html and Backend/005_cents.sql.
static NSInteger Decimals(id code){
 if(![code isKindOfClass:NSString.class]||![code length])return 0;
 return [@[@"AFN",@"UZS",@"IRR",@"JPY",@"KZT",@"KGS"] containsObject:code]?0:2;
}
// PKCE: a one-time secret kept on this phone; only its hash goes into the email link request.
// The link's code can be turned into a session only together with this secret, so only this phone can use it.
static NSDictionary *NewPKCE(void){
 uint8_t random[32];if(SecRandomCopyBytes(kSecRandomDefault,32,random)!=errSecSuccess)return nil;
 NSString *verifier=[[[[NSData dataWithBytes:random length:32]base64EncodedStringWithOptions:0]stringByReplacingOccurrencesOfString:@"+" withString:@"-"]stringByReplacingOccurrencesOfString:@"/" withString:@"_"];verifier=[verifier stringByReplacingOccurrencesOfString:@"=" withString:@""];
 unsigned char hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256(verifier.UTF8String,(CC_LONG)[verifier lengthOfBytesUsingEncoding:NSUTF8StringEncoding],hash);
 NSString *challenge=[[[[NSData dataWithBytes:hash length:sizeof(hash)]base64EncodedStringWithOptions:0]stringByReplacingOccurrencesOfString:@"+" withString:@"-"]stringByReplacingOccurrencesOfString:@"/" withString:@"_"];challenge=[challenge stringByReplacingOccurrencesOfString:@"=" withString:@""];
 return @{@"verifier":verifier,@"challenge":challenge};
}
static NSUInteger CategoryIndex(NSArray *custom,NSString *name){if(!name)return NSNotFound;for(NSUInteger i=0;i<custom.count;i++)if([custom[i][@"name"] isEqual:name])return i;return NSNotFound;}
// Applies one change to a state on this phone (C++ does the checking), exactly like the
// server will later. Custom categories are matched by name, like the server does for
// queued changes, so the result is the same even if categories moved on another phone.
static NSDictionary *ApplyOp(NSDictionary *state,NSDictionary *params,NSString **error){
 NSString *a=params[@"action"];NSMutableDictionary *next=state.mutableCopy;
 if([a isEqual:@"currency"]){
  // Same rescale as the server: whole-unit currencies <-> cents currencies (x100 or /100, rounded, min 1).
  NSInteger from=Decimals(state[@"currency"]),to=Decimals(params[@"code"]);
  if(from!=to){
   long long (^conv)(long long)=^long long(long long v){return to>from?v*100:MAX(1LL,(v+50)/100);};
   NSMutableArray *ex=[NSMutableArray array];for(NSDictionary *e in state[@"expenses"]){NSMutableDictionary *m=e.mutableCopy;m[@"amount"]=@(conv([e[@"amount"] longLongValue]));[ex addObject:m];}
   NSMutableDictionary *bu=[NSMutableDictionary dictionary];NSDictionary *ob=state[@"budgets"];for(NSString *k in ob)bu[k]=@(conv([ob[k] longLongValue]));
   next[@"expenses"]=ex;next[@"budgets"]=bu;
  }
  next[@"currency"]=params[@"code"];return next;
 }
 NSMutableDictionary *q=[NSMutableDictionary dictionary];
 for(NSString *k in @[@"action",@"amount",@"category",@"date",@"note",@"month",@"name",@"emoji"])if(params[k])q[k]=params[k];
 NSArray *custom=[state[@"customCategories"] isKindOfClass:NSArray.class]?state[@"customCategories"]:@[];
 if([a isEqual:@"expense"]&&params[@"category_name"]){NSUInteger i=CategoryIndex(custom,params[@"category_name"]);q[@"category"]=i==NSNotFound?@"6":[NSString stringWithFormat:@"%lu",(unsigned long)(i+7)];}
 if([a isEqual:@"delete_category"]){NSUInteger i=CategoryIndex(custom,params[@"name"]);if(i==NSNotFound)return state;q[@"category"]=[NSString stringWithFormat:@"%lu",(unsigned long)(i+7)];q[@"emoji"]=custom[i][@"emoji"];}
 NSDictionary *s=NativeRun(state,FormEncode(q));
 if(!s||s[@"error"]){if(error)*error=s[@"error"]?:@"Validation failed";return nil;}
 for(NSString *k in @[@"expenses",@"budgets",@"closed",@"customCategories",@"xp",@"today"])if(s[k])next[k]=s[k];
 return next;
}
static NSDictionary *NativeRun(NSDictionary *state,NSString *payload){
 // C++ validates the proposed action against a temporary, account-scoped snapshot.
 // It never opens the Mac store or the old anonymous phone data file.
 std::ostringstream out;out<<"BYTEFORCE1\n";
 for(NSDictionary *c in state[@"customCategories"])out<<"C "<<std::quoted([c[@"name"] UTF8String])<<' '<<std::quoted([c[@"emoji"] UTF8String])<<'\n';
 for(NSString *m in state[@"budgets"])out<<"B "<<m.UTF8String<<' '<<[state[@"budgets"][m] longLongValue]<<'\n';
 for(NSString *m in state[@"closed"])out<<"R "<<m.UTF8String<<'\n';
 for(NSDictionary *e in state[@"expenses"])out<<"E "<<[e[@"amount"] longLongValue]<<' '<<[e[@"category"] intValue]<<' '<<[e[@"date"] UTF8String]<<' '<<std::quoted([e[@"note"] UTF8String])<<'\n';
 NSString *path=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"bf-validate-" stringByAppendingString:NSUUID.UUID.UUIDString]];
 std::string snapshotText=out.str();NSData *bytes=[NSData dataWithBytes:snapshotText.data() length:snapshotText.size()];
 if(![bytes writeToFile:path options:NSDataWritingAtomic|NSDataWritingFileProtectionComplete error:nil])return @{@"error":@"Local validation is unavailable"};
 char *p=BFInitialize(path.UTF8String);NSDictionary *s=p?[NSJSONSerialization JSONObjectWithData:[[NSString stringWithUTF8String:p] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil]:nil;BFFree(p);
 if(s&&!s[@"error"]){p=BFRequest("update",payload.UTF8String);s=p?[NSJSONSerialization JSONObjectWithData:[[NSString stringWithUTF8String:p] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil]:nil;BFFree(p);}
 [[NSFileManager defaultManager]removeItemAtPath:path error:nil];[[NSFileManager defaultManager]removeItemAtPath:[path stringByAppendingString:@".tmp"] error:nil];
 return [s isKindOfClass:NSDictionary.class]?s:@{@"error":@"Validation failed"};
}

@interface BFPhoneBridge ()
@property(nonatomic,strong) NSDictionary *session;
@property(nonatomic,strong) NSDictionary *snapshot;
@property(nonatomic,assign) BOOL busy;
@property(nonatomic,assign) BOOL recovery;
@property(nonatomic,copy) NSString *callbackError;
// Offline mode: the last state the server confirmed, the changes still waiting to be sent,
// and what the user sees (server state + waiting changes). Saved per account on this phone.
@property(nonatomic,strong) NSMutableArray *queue;
@property(nonatomic,strong) NSDictionary *local;
@property(nonatomic,copy) NSString *cacheUser;
@property(nonatomic,assign) BOOL syncing;
@property(nonatomic,assign) BOOL offline;
@property(nonatomic,assign) NSInteger failed;
@property(nonatomic,assign) double syncedAt;
@property(nonatomic,strong) NSMutableArray *syncWaiters;
@property(nonatomic,strong) NSMutableArray *tokenWaiters;
@property(nonatomic,strong) NSTimer *retryTimer;
@end
@implementation BFPhoneBridge
- (instancetype)init {self=[super init];if(self){self.session=KeyRead(@"session");self.recovery=[self.session[@"recovery"] boolValue];self.queue=[NSMutableArray array];self.syncWaiters=[NSMutableArray array];
 [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){if(self.session&&!self.recovery)[self sync:nil];}];}return self;}
#pragma mark Offline cache
- (NSURL *)cacheURL {
 NSString *uid=self.session[@"user_id"];
 if(uid.length<10||[uid rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF-"] invertedSet]].location!=NSNotFound)return nil;
 NSURL *support=[NSFileManager.defaultManager URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:nil];
 NSURL *dir=[support URLByAppendingPathComponent:@"PhoneSync" isDirectory:YES];
 [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:@{NSFileProtectionKey:NSFileProtectionComplete} error:nil];
 return [dir URLByAppendingPathComponent:[uid.lowercaseString stringByAppendingString:@".json"]];
}
- (void)loadCache {
 NSString *uid=self.session[@"user_id"];if(!uid||[self.cacheUser isEqual:uid])return;
 self.cacheUser=uid;self.snapshot=nil;self.local=nil;self.queue=[NSMutableArray array];self.failed=0;self.syncedAt=0;self.offline=NO;
 NSURL *u=[self cacheURL];NSData *d=u?[NSData dataWithContentsOfURL:u]:nil;NSDictionary *c=d?[NSJSONSerialization JSONObjectWithData:d options:0 error:nil]:nil;
 if(![c isKindOfClass:NSDictionary.class]||![c[@"server"] isKindOfClass:NSDictionary.class])return;
 self.snapshot=c[@"server"];if([c[@"queue"] isKindOfClass:NSArray.class])self.queue=[c[@"queue"] mutableCopy];self.syncedAt=[c[@"syncedAt"] doubleValue];[self recompute];
}
- (BOOL)saveCache {
 NSURL *u=[self cacheURL];if(!u||!self.snapshot)return NO;
 NSData *d=[NSJSONSerialization dataWithJSONObject:@{@"server":self.snapshot,@"queue":self.queue,@"syncedAt":@(self.syncedAt)} options:0 error:nil];
 return d&&[d writeToURL:u options:NSDataWritingAtomic|NSDataWritingFileProtectionComplete error:nil];
}
- (void)forgetCache:(BOOL)deleteFile {
 if(deleteFile){NSURL *u=[self cacheURL];if(u)[NSFileManager.defaultManager removeItemAtURL:u error:nil];}
 self.cacheUser=nil;self.snapshot=nil;self.local=nil;self.queue=[NSMutableArray array];self.failed=0;self.offline=NO;[self.retryTimer invalidate];self.retryTimer=nil;
}
- (void)recompute {
 if(!self.snapshot){self.local=nil;return;}
 NSDictionary *s=self.snapshot;for(NSDictionary *op in self.queue){NSDictionary *n=ApplyOp(s,op[@"p"],nil);if(n)s=n;}
 self.local=s;
}
- (NSDictionary *)stateReply {
 NSMutableDictionary *r=self.local.mutableCopy;
 r[@"sync"]=@{@"pending":@(self.queue.count),@"offline":@(self.offline),@"failed":@(self.failed),@"syncedAt":@(self.syncedAt)};
 self.failed=0;return r;
}
- (void)pushState {
 if(!self.local||!self.webView)return;
 NSData *d=[NSJSONSerialization dataWithJSONObject:[self stateReply] options:0 error:nil];if(!d)return;
 NSString *js=[NSString stringWithFormat:@"window.dispatchEvent(new CustomEvent('phoneSync',{detail:%@}))",[[NSString alloc]initWithData:d encoding:NSUTF8StringEncoding]];
 [self.webView evaluateJavaScript:js completionHandler:nil];
}
#pragma mark Two-step verification
- (BOOL)setMfaPending:(BOOL)pending {
 if(!self.session)return NO;NSMutableDictionary *s=self.session.mutableCopy;s[@"mfa"]=@(pending);
 if(!KeyWrite(@"session",s))return NO;self.session=s;return YES;
}
// Asks the server for a one-time challenge, then checks the 6-digit code against it.
// Success returns a new, stronger session (aal2).
- (void)verifyCode:(NSString *)code factor:(NSString *)fid token:(NSString *)token completion:(BFResult)completion {
 if(!SafeId(fid)||!ValidCode(code)){completion(nil,@"mfa_invalid");return;}
 NSString *base=[@"/auth/v1/factors/" stringByAppendingString:fid];
 [self http:[base stringByAppendingString:@"/challenge"] method:@"POST" body:@{} token:token completion:^(NSDictionary *ch,NSString *e){
  if(e||![ch[@"id"] isKindOfClass:NSString.class]){completion(nil,e?:@"mfa_invalid");return;}
  [self http:[base stringByAppendingString:@"/verify"] method:@"POST" body:@{@"challenge_id":ch[@"id"],@"code":code} token:token completion:completion];
 }];
}
- (void)deleteFactors:(NSArray *)ids token:(NSString *)token then:(void (^)(void))next {
 if(!ids.count){next();return;}
 [self http:[@"/auth/v1/factors/" stringByAppendingString:ids.firstObject] method:@"DELETE" body:nil token:token completion:^(NSDictionary *r,NSString *e){
  [self deleteFactors:[ids subarrayWithRange:NSMakeRange(1,ids.count-1)] token:token then:next];
 }];
}
- (void)mfaOperation:(NSString *)op params:(NSDictionary *)p done:(void (^)(NSDictionary *))done {
 if(!self.session||self.recovery){done(@{@"error":@"auth_required"});return;}
 NSString *code=p[@"code"]?:@"";
 if([self.session[@"mfa"] boolValue]&&![op isEqual:@"mfa_verify"]){done(@{@"error":@"mfa_required"});return;}
 [self token:^(NSString *token,NSString *err){
  if(err){done(@{@"error":err});return;}
  [self http:@"/auth/v1/user" method:@"GET" body:nil token:token completion:^(NSDictionary *u,NSString *e){
   if(e){done(@{@"error":e});return;}
   NSDictionary *f=VerifiedTOTP(u);
   if([op isEqual:@"mfa_status"]){done(@{@"enabled":@(f!=nil)});return;}
   if([op isEqual:@"mfa_verify"]&&!f){[self setMfaPending:NO];done(@{@"signedIn":@YES,@"email":self.session[@"email"]?:@""});[self sync:nil];return;}
   if([op isEqual:@"mfa_verify"]||[op isEqual:@"mfa_confirm"]||[op isEqual:@"mfa_disable"]){
    NSString *fid=[op isEqual:@"mfa_confirm"]?p[@"factor"]:f[@"id"];
    if([op isEqual:@"mfa_disable"]&&!f){done(@{@"enabled":@NO});return;}
    [self verifyCode:code factor:fid token:token completion:^(NSDictionary *s,NSString *e2){
     if(e2){done(@{@"error":e2});return;}
     if(![self saveSession:s recovery:NO]||![self setMfaPending:NO]){done(@{@"error":@"secure_storage_error"});return;}
     if([op isEqual:@"mfa_disable"]){
      [self http:[@"/auth/v1/factors/" stringByAppendingString:fid] method:@"DELETE" body:nil token:self.session[@"access_token"] completion:^(NSDictionary *r,NSString *e3){done(e3?@{@"error":e3}:@{@"enabled":@NO});}];return;
     }
     done(@{@"enabled":@YES,@"signedIn":@YES,@"email":self.session[@"email"]?:@""});[self sync:nil];
    }];return;
   }
   if([op isEqual:@"mfa_enroll"]){
    if(f){done(@{@"error":@"mfa_already_on"});return;}
    // Remove unfinished earlier attempts first, so a new setup always starts clean.
    NSMutableArray *old=[NSMutableArray array];
    for(NSDictionary *x in ([u[@"factors"] isKindOfClass:NSArray.class]?u[@"factors"]:@[]))if([x isKindOfClass:NSDictionary.class]&&[x[@"factor_type"] isEqual:@"totp"]&&![x[@"status"] isEqual:@"verified"]&&SafeId(x[@"id"]))[old addObject:x[@"id"]];
    [self deleteFactors:old token:token then:^{
     [self http:@"/auth/v1/factors" method:@"POST" body:@{@"factor_type":@"totp",@"issuer":@"Byte Force",@"friendly_name":[NSString stringWithFormat:@"Authenticator %lld",(long long)NSDate.date.timeIntervalSince1970]} token:token completion:^(NSDictionary *r,NSString *e4){
      if(e4){done(@{@"error":e4});return;}
      NSDictionary *t=r[@"totp"];if(!SafeId(r[@"id"])||![t isKindOfClass:NSDictionary.class]){done(@{@"error":@"mfa_unavailable"});return;}
      done(@{@"factor":r[@"id"],@"secret":t[@"secret"]?:@"",@"uri":t[@"uri"]?:@"",@"qr":t[@"qr_code"]?:@""});
     }];
    }];return;
   }
   done(@{@"error":@"Unknown operation"});
  }];
 }];
}
#pragma mark Sync with the server
// Downloads the latest server state, then sends waiting changes one by one, oldest first.
// Each change has its own id, so the server ignores one it already saved.
// No internet -> stop and try again later. Server refuses a change (e.g. the month was
// closed on another phone) -> drop that one change and tell the user.
- (void)sync:(void (^)(NSString *))completion {
 if(completion)[self.syncWaiters addObject:completion];
 if(self.syncing)return;
 if(!self.session||self.recovery){[self endSync:@"auth_required" changed:NO];return;}
 if([self.session[@"mfa"] boolValue]){[self endSync:@"mfa_required" changed:NO];return;}
 [self loadCache];self.syncing=YES;NSString *user=self.session[@"user_id"];
 [self token:^(NSString *token,NSString *err){
  if(err||![user isEqual:self.session[@"user_id"]]){[self endSync:err?:@"auth_required" changed:NO];return;}
  [self http:@"/rest/v1/rpc/byteforce_action" method:@"POST" body:@{@"p":@{@"action":@"state"}} token:token completion:^(NSDictionary *s,NSString *e){
   if(![user isEqual:self.session[@"user_id"]]){[self endSync:@"auth_required" changed:NO];return;}
   if(e){[self endSync:e changed:NO];return;}
   self.snapshot=s;[self flush:token user:user];
  }];
 }];
}
- (void)flush:(NSString *)token user:(NSString *)user {
 if(!self.queue.count){self.syncedAt=NSDate.date.timeIntervalSince1970;[self recompute];[self saveCache];[self endSync:nil changed:YES];return;}
 NSDictionary *op=self.queue.firstObject;NSMutableDictionary *params=[op[@"p"] mutableCopy];params[@"op_id"]=op[@"id"];
 [self http:@"/rest/v1/rpc/byteforce_action" method:@"POST" body:@{@"p":params} token:token completion:^(NSDictionary *s,NSString *e){
  if(![user isEqual:self.session[@"user_id"]]){[self endSync:@"auth_required" changed:NO];return;}
  if(e&&![e hasPrefix:@"rejected:"]){[self recompute];[self saveCache];[self endSync:e changed:YES];return;}
  if(s)self.snapshot=s;else self.failed++;
  if(self.queue.count&&[self.queue.firstObject[@"id"] isEqual:op[@"id"]])[self.queue removeObjectAtIndex:0];
  [self saveCache];[self flush:token user:user];
 }];
}
- (void)endSync:(NSString *)err changed:(BOOL)changed {
 self.syncing=NO;self.offline=[err isEqual:@"network_error"];
 // Two-step verification was turned on from another phone: this phone must enter a code.
 if([err isEqual:@"mfa_required"]&&self.session&&![self.session[@"mfa"] boolValue]){[self setMfaPending:YES];[self notifyChanged];}
 NSArray *waiters=self.syncWaiters.copy;[self.syncWaiters removeAllObjects];
 [self pushState];
 for(void (^w)(NSString *) in waiters)w(err);
 [self.retryTimer invalidate];self.retryTimer=nil;
 if(self.session&&!self.recovery&&(self.queue.count||self.offline))
  self.retryTimer=[NSTimer scheduledTimerWithTimeInterval:30 repeats:NO block:^(NSTimer *t){[self sync:nil];}];
}
- (void)http:(NSString *)path method:(NSString *)method body:(NSDictionary *)body token:(NSString *)token completion:(BFResult)completion {
 NSMutableURLRequest *r=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:[BFBase stringByAppendingString:path]]];r.HTTPMethod=method;r.timeoutInterval=25;
 [r setValue:BFPublicKey forHTTPHeaderField:@"apikey"];[r setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
 if(token.length)[r setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
 if(body)r.HTTPBody=[NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
 [[[NSURLSession sharedSession]dataTaskWithRequest:r completionHandler:^(NSData *d,NSURLResponse *response,NSError *err){
  dispatch_async(dispatch_get_main_queue(),^{
   if(err){completion(nil,@"network_error");return;}
   NSInteger status=[(NSHTTPURLResponse *)response statusCode];NSDictionary *obj=d.length?[NSJSONSerialization JSONObjectWithData:d options:0 error:nil]:@{};
   if(![obj isKindOfClass:NSDictionary.class])obj=@{};
   if(status<200||status>=300){NSString *code=obj[@"error_code"]?:obj[@"code"];NSString *message=obj[@"msg"]?:obj[@"message"]?:obj[@"error_description"]?:@"Request failed";
    if([code isEqual:@"40001"])message=@"sync_conflict";
    else if([code isEqual:@"P0001"])message=[@"rejected:" stringByAppendingString:message]; // the server checked this change and said no
    else if([message isEqual:@"mfa_required"]||[code isEqual:@"insufficient_aal"])message=@"mfa_required";
    else if([code hasPrefix:@"mfa_verification"]||[code isEqual:@"mfa_challenge_expired"]||[message rangeOfString:@"TOTP" options:NSCaseInsensitiveSearch].location!=NSNotFound)message=@"mfa_invalid";
    else if([code hasPrefix:@"mfa_"]&&[code hasSuffix:@"not_enabled"])message=@"mfa_unavailable";
    else if([code isEqual:@"email_address_not_authorized"]||[message.lowercaseString containsString:@"email address not authorized"])message=@"email_service_required";
    else if(status==429)message=@"rate_limited";
    else if([code isEqual:@"email_not_confirmed"])message=@"email_not_confirmed";
    else if([code isEqual:@"invalid_credentials"])message=@"invalid_credentials";
    completion(nil,message);return;}
   completion(obj,nil);
  });
 }]resume];
}
- (BOOL)saveSession:(NSDictionary *)raw recovery:(BOOL)recovery {
 if(![raw[@"access_token"] isKindOfClass:NSString.class]||![raw[@"refresh_token"] isKindOfClass:NSString.class]||![raw[@"user"] isKindOfClass:NSDictionary.class])return NO;
 NSDictionary *user=raw[@"user"];if(![user[@"id"] isKindOfClass:NSString.class])return NO;
 NSMutableDictionary *s=[@{@"access_token":raw[@"access_token"],@"refresh_token":raw[@"refresh_token"],@"user_id":user[@"id"],@"email":user[@"email"]?:@"",@"expires_at":@([NSDate.date timeIntervalSince1970]+[raw[@"expires_in"] doubleValue]),@"recovery":@(recovery)} mutableCopy];
 BOOL sameUser=[self.session[@"user_id"] isEqual:s[@"user_id"]];
 // Still waiting for the authenticator code? Keep waiting until a session passes it (aal2).
 if(sameUser&&[self.session[@"mfa"] boolValue]&&!IsAAL2(s[@"access_token"]))s[@"mfa"]=@YES;
 if(!KeyWrite(@"session",s))return NO;if(!sameUser)[self forgetCache:NO];self.session=s;self.recovery=recovery;return YES;
}
- (void)token:(void (^)(NSString *,NSString *))completion {
 if(!self.session){completion(nil,@"auth_required");return;}
 if([self.session[@"expires_at"] doubleValue]>NSDate.date.timeIntervalSince1970+60){completion(self.session[@"access_token"],nil);return;}
 // Only one refresh at a time: a refresh token can be used once, so callers wait for the same result.
 if(self.tokenWaiters){[self.tokenWaiters addObject:completion];return;}
 self.tokenWaiters=[NSMutableArray arrayWithObject:completion];
 [self http:@"/auth/v1/token?grant_type=refresh_token" method:@"POST" body:@{@"refresh_token":self.session[@"refresh_token"]} token:nil completion:^(NSDictionary *result,NSString *error){
  NSArray *waiters=self.tokenWaiters;self.tokenWaiters=nil;NSString *token=nil;
  if(error){if(![error isEqual:@"network_error"]){KeyWrite(@"session",nil);[self forgetCache:NO];self.session=nil;}}
  else if(![self saveSession:result recovery:self.recovery])error=@"secure_storage_error";
  else token=self.session[@"access_token"];
  for(void (^w)(NSString *,NSString *) in waiters)w(token,error);
 }];
}
- (void)notifyChanged { [self.webView evaluateJavaScript:@"window.dispatchEvent(new Event('phoneAuthChanged'))" completionHandler:nil]; }
- (void)handleRecoveryURL:(NSURL *)url {
 if(![url.scheme isEqual:@"byteforce-auth"]||![url.host isEqual:@"callback"])return;
 NSURLComponents *parts=[NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];NSMutableDictionary *q=[NSMutableDictionary dictionary];for(NSURLQueryItem *item in parts.queryItems)if(item.value)q[item.name]=item.value;
 // Ignore implicit access-token fragments; only a PKCE-bound recovery code is accepted.
 NSString *code=q[@"code"];
 if(!code.length){self.callbackError=q[@"error_description"]?:@"email_confirmed";[self notifyChanged];return;}
 // A sign-up confirmation (valid 2 days) or a password reset (valid 30 minutes): try the newest one first.
 NSMutableArray *flows=[NSMutableArray array];double now=NSDate.date.timeIntervalSince1970;
 NSDictionary *pr=KeyRead(@"pendingRecovery"),*ps=KeyRead(@"pendingSignup");
 if(pr&&now-[pr[@"created"] doubleValue]<=1800)[flows addObject:@{@"kind":@"pendingRecovery",@"p":pr}];
 if(ps&&now-[ps[@"created"] doubleValue]<=172800)[flows addObject:@{@"kind":@"pendingSignup",@"p":ps}];
 [flows sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [b[@"p"][@"created"] compare:a[@"p"][@"created"]];}];
 if(!flows.count){self.callbackError=pr?@"recovery_expired":@"email_confirmed";[self notifyChanged];return;}
 if(self.busy){self.callbackError=@"Try opening the email link again.";[self notifyChanged];return;}self.busy=YES;
 [self exchange:code flows:flows lastError:nil];
}
- (void)exchange:(NSString *)code flows:(NSArray *)flows lastError:(NSString *)lastError {
 if(!flows.count){self.busy=NO;self.callbackError=lastError?:@"email_confirmed";[self notifyChanged];return;}
 NSDictionary *f=flows.firstObject;NSArray *rest=[flows subarrayWithRange:NSMakeRange(1,flows.count-1)];
 [self http:@"/auth/v1/token?grant_type=pkce" method:@"POST" body:@{@"auth_code":code,@"code_verifier":f[@"p"][@"verifier"]?:@""} token:nil completion:^(NSDictionary *s,NSString *err){
  if(err){[self exchange:code flows:rest lastError:err];return;}
  BOOL recovery=[f[@"kind"] isEqual:@"pendingRecovery"];
  KeyWrite(f[@"kind"],nil);self.busy=NO;
  if(![self saveSession:s recovery:recovery])self.callbackError=@"secure_storage_error";
  // A new account was confirmed on this phone: signed in straight away, no typing again.
  else if(!recovery)[self setMfaPending:VerifiedTOTP(s[@"user"])!=nil&&!IsAAL2(s[@"access_token"])];
  [self notifyChanged];
 }];
}
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message replyHandler:(void (^)(id,NSString *))reply {
 // iOS can report the same bundle using /var and /private/var paths.
 // Compare resolved file identities, not a raw path-prefix string. Only our exact
 // phone.html main document is allowed, never another file in the bundle.
 NSURL *expected=[NSBundle.mainBundle URLForResource:@"phone" withExtension:@"html"];
 NSURL *loaded=message.webView.URL;
 NSURL *source=message.frameInfo.request.URL;
 NSString *(^canonical)(NSURL *)=^NSString *(NSURL *u){return u.isFileURL?u.path.stringByResolvingSymlinksInPath.stringByStandardizingPath:nil;};
 NSString *target=canonical(expected),*current=canonical(loaded),*origin=canonical(source);
 BOOL trusted=target.length && [target isEqualToString:current] && (!source || [target isEqualToString:origin]);
 if(!message.frameInfo.isMainFrame||!trusted||![message.body isKindOfClass:NSDictionary.class]){reply(@{@"error":@"app_document_error"},nil);return;}
 NSDictionary *body=message.body;NSString *op=body[@"op"],*payload=body[@"payload"];
 if(![op isKindOfClass:NSString.class]||![payload isKindOfClass:NSString.class]||payload.length>20000){reply(nil,@"Invalid request");return;}
 if([op isEqualToString:@"theme"]){
  NSString *choice=Parameters(payload)[@"theme"];BOOL light=[choice isEqualToString:@"light"];
  if(!light&&![choice isEqualToString:@"dark"]){reply(@{@"error":@"Invalid theme"},nil);return;}
  UIViewController *vc=self.webView.window.rootViewController;
  vc.overrideUserInterfaceStyle=light?UIUserInterfaceStyleLight:UIUserInterfaceStyleDark;
  UIColor *bg=light?[UIColor colorWithRed:.965 green:.953 blue:.929 alpha:1]:[UIColor colorWithRed:.035 green:.043 blue:.071 alpha:1];
  vc.view.backgroundColor=bg;self.webView.backgroundColor=bg;self.webView.scrollView.backgroundColor=bg;
  reply(@{@"theme":choice},nil);return;
 }
 if(self.busy){reply(@{ @"error":@"busy" },nil);return;}self.busy=YES;
 void (^done)(NSDictionary *)=^(NSDictionary *r){self.busy=NO;reply(r?:@{},nil);};
 NSDictionary *p=Parameters(payload);NSString *email=[p[@"email"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];NSString *password=p[@"password"]?:@"";
 if([op isEqual:@"session"]){NSString *notice=self.callbackError;self.callbackError=nil;done(@{@"signedIn":@(self.session!=nil),@"recovery":@(self.recovery),@"email":self.session[@"email"]?:@"",@"notice":notice?:@"",@"mfaRequired":@([self.session[@"mfa"] boolValue])});return;}
 if([op isEqual:@"signup"]||[op isEqual:@"signin"]){
  if(email.length<3||email.length>254||![email containsString:@"@"]||password.length<10){done(@{@"error":@"invalid_form"});return;}
  BOOL signup=[op isEqual:@"signup"];NSString *path=signup?@"/auth/v1/signup?redirect_to=byteforce-auth%3A%2F%2Fcallback":@"/auth/v1/token?grant_type=password";
  NSMutableDictionary *body=[@{@"email":email,@"password":password} mutableCopy];
  if(signup){
   // The confirmation link then carries a code that signs the new account in on this phone.
   NSDictionary *pk=NewPKCE();if(!pk||!KeyWrite(@"pendingSignup",@{@"verifier":pk[@"verifier"],@"created":@(NSDate.date.timeIntervalSince1970)})){done(@{@"error":@"secure_storage_error"});return;}
   body[@"code_challenge"]=pk[@"challenge"];body[@"code_challenge_method"]=@"s256";
  }
  [self http:path method:@"POST" body:body token:nil completion:^(NSDictionary *s,NSString *err){
   if(err){if(signup)KeyWrite(@"pendingSignup",nil);done(@{@"error":err});return;}if(signup){done(@{@"verificationSent":@YES});return;}
   if(![self saveSession:s recovery:NO]){done(@{@"error":@"secure_storage_error"});return;}
   // Two-step verification on: the password alone is not enough, ask for the authenticator code.
   BOOL needCode=VerifiedTOTP(s[@"user"])!=nil&&!IsAAL2(s[@"access_token"]);
   if(![self setMfaPending:needCode]){done(@{@"error":@"secure_storage_error"});return;}
   done(needCode?@{@"mfaRequired":@YES,@"email":self.session[@"email"]}:@{@"signedIn":@YES,@"email":self.session[@"email"]});
  }];return;
 }
 if([op isEqual:@"recover"]){
  if(!email.length||![email containsString:@"@"]){done(@{@"error":@"invalid_form"});return;}
  uint8_t random[32];if(SecRandomCopyBytes(kSecRandomDefault,32,random)!=errSecSuccess){done(@{@"error":@"secure_storage_error"});return;}
  NSString *verifier=[[[[NSData dataWithBytes:random length:32]base64EncodedStringWithOptions:0]stringByReplacingOccurrencesOfString:@"+" withString:@"-"]stringByReplacingOccurrencesOfString:@"/" withString:@"_"];verifier=[verifier stringByReplacingOccurrencesOfString:@"=" withString:@""];
  unsigned char hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256(verifier.UTF8String,(CC_LONG)[verifier lengthOfBytesUsingEncoding:NSUTF8StringEncoding],hash);
  NSString *challenge=[[[[NSData dataWithBytes:hash length:sizeof(hash)]base64EncodedStringWithOptions:0]stringByReplacingOccurrencesOfString:@"+" withString:@"-"]stringByReplacingOccurrencesOfString:@"/" withString:@"_"];challenge=[challenge stringByReplacingOccurrencesOfString:@"=" withString:@""];
  if(!KeyWrite(@"pendingRecovery",@{@"verifier":verifier,@"created":@(NSDate.date.timeIntervalSince1970)})){done(@{@"error":@"secure_storage_error"});return;}
  [self http:@"/auth/v1/recover?redirect_to=byteforce-auth%3A%2F%2Fcallback" method:@"POST" body:@{@"email":email,@"code_challenge":challenge,@"code_challenge_method":@"s256"} token:nil completion:^(NSDictionary *s,NSString *err){if(err)KeyWrite(@"pendingRecovery",nil);done(err?@{@"error":err}:@{@"emailSent":@YES});}];return;
 }
 if([op isEqual:@"resend"]){[self http:@"/auth/v1/resend" method:@"POST" body:@{@"type":@"signup",@"email":email?:@"",@"email_redirect_to":@"byteforce-auth://callback"} token:nil completion:^(NSDictionary *s,NSString *err){done(err?@{@"error":err}:@{@"emailSent":@YES});}];return;}
 if([op isEqual:@"signout"]){
  // Changes not yet sent stay on this phone (encrypted) and are sent at the next sign-in.
  [self loadCache];if(self.queue.count&&![p[@"force"] isEqual:@"1"]){done(@{@"error":@"unsynced_changes",@"pending":@(self.queue.count)});return;}
  BOOL keep=self.queue.count>0;
  NSString *token=self.session[@"access_token"];[self forgetCache:!keep];if(!KeyWrite(@"session",nil)){done(@{@"error":@"secure_storage_error"});return;}KeyWrite(@"pendingRecovery",nil);self.session=nil;self.recovery=NO;
  if(token.length)[self http:@"/auth/v1/logout?scope=local" method:@"POST" body:@{} token:token completion:^(NSDictionary *s,NSString *e){done(@{@"signedIn":@NO});}];else done(@{@"signedIn":@NO});return;
 }
 if([op isEqual:@"password"]){
  if(!self.recovery||password.length<10){done(@{@"error":@"recovery_required"});return;}
  NSString *code=p[@"code"]?:@"";
  [self token:^(NSString *token,NSString *err){if(err){done(@{@"error":err});return;}
   void (^put)(NSString *)=^(NSString *tk){[self http:@"/auth/v1/user" method:@"PUT" body:@{@"password":password} token:tk completion:^(NSDictionary *s,NSString *e){if(e){done(@{@"error":e});return;}self.recovery=NO;NSMutableDictionary *session=self.session.mutableCopy;session[@"recovery"]=@NO;session[@"mfa"]=@NO;self.session=session;if(!KeyWrite(@"session",session)){done(@{@"error":@"secure_storage_error"});return;}done(@{@"signedIn":@YES});}];};
   // With two-step verification on, a reset link alone cannot change the password: the code is needed too.
   [self http:@"/auth/v1/user" method:@"GET" body:nil token:token completion:^(NSDictionary *u,NSString *e){
    if(e){done(@{@"error":e});return;}NSDictionary *f=VerifiedTOTP(u);
    if(!f||IsAAL2(token)){put(token);return;}
    if(!ValidCode(code)){done(@{@"error":@"mfa_required"});return;}
    [self verifyCode:code factor:f[@"id"] token:token completion:^(NSDictionary *s2,NSString *e2){if(e2){done(@{@"error":e2});return;}if(![self saveSession:s2 recovery:YES]){done(@{@"error":@"secure_storage_error"});return;}put(self.session[@"access_token"]);}];
   }];
  }];return;
 }
 if(self.recovery){done(@{@"error":@"recovery_required"});return;}
 if(!self.session){done(@{@"error":@"auth_required"});return;}
 if([op isEqual:@"mfa_copy"]){NSString *t=p[@"text"]?:@"";if(!t.length||t.length>64){done(@{@"error":@"invalid_form"});return;}UIPasteboard.generalPasteboard.string=t;done(@{@"copied":@YES});return;}
 if([op isEqual:@"mfa_open"]){NSURL *u=[NSURL URLWithString:p[@"uri"]?:@""];if(![u.scheme isEqual:@"otpauth"]){done(@{@"error":@"invalid_form"});return;}[UIApplication.sharedApplication openURL:u options:@{} completionHandler:^(BOOL ok){done(ok?@{@"opened":@YES}:@{@"error":@"no_authenticator"});}];return;}
 if([@[@"mfa_status",@"mfa_enroll",@"mfa_confirm",@"mfa_disable",@"mfa_verify"] containsObject:op]){[self mfaOperation:op params:p done:done];return;}
 if([self.session[@"mfa"] boolValue]){done(@{@"error":@"mfa_required"});return;}
 if([op isEqual:@"state"]){
  // Show what is saved on this phone right away (works offline), then sync in the background.
  [self loadCache];
  if(self.local){done([self stateReply]);[self sync:nil];return;}
  // First time on this phone for this account: one online load is needed.
  [self sync:^(NSString *err){if(!self.local){done(@{@"error":err?:@"network_error"});return;}done([self stateReply]);}];return;
 }
 if([op isEqual:@"update"]){
  [self loadCache];if(!self.local){done(@{@"error":@"sync_conflict"});return;}
  NSMutableDictionary *params=[NSMutableDictionary dictionary];
  for(NSString *k in @[@"action",@"amount",@"category",@"date",@"note",@"month",@"name",@"emoji",@"code"])if([p[k] isKindOfClass:NSString.class])params[k]=p[k];
  NSString *a=params[@"action"]?:@"";
  if(![@[@"expense",@"category",@"delete_category",@"budget",@"reward",@"currency"] containsObject:a]){done(@{@"error":@"Unknown operation"});return;}
  if([a isEqual:@"currency"]){NSString *code=params[@"code"];if(code.length!=3||[code rangeOfCharacterFromSet:[[NSCharacterSet uppercaseLetterCharacterSet] invertedSet]].location!=NSNotFound){done(@{@"error":@"invalid_form"});return;}}
  NSInteger cat=[params[@"category"] integerValue]-1;NSArray *custom=self.local[@"customCategories"];
  if([a isEqual:@"expense"]&&cat>=6){if(cat-6>=(NSInteger)custom.count){done(@{@"error":@"sync_conflict"});return;}params[@"category_name"]=custom[cat-6][@"name"];params[@"category_emoji"]=custom[cat-6][@"emoji"];}
  NSString *invalid=nil;NSDictionary *next=ApplyOp(self.local,params,&invalid);
  if(!next){done(@{@"error":invalid?:@"Validation failed"});return;}
  [self.queue addObject:@{@"id":NSUUID.UUID.UUIDString.lowercaseString,@"p":params}];
  if(![self saveCache]){[self.queue removeLastObject];done(@{@"error":@"secure_storage_error"});return;}
  self.local=next;done([self stateReply]);[self sync:nil];return;
 }
 if(![op isEqual:@"delete_account"]){done(@{@"error":@"Unknown operation"});return;}
 [self token:^(NSString *token,NSString *err){
  if(err){done(@{@"error":err});return;}
  if([op isEqual:@"delete_account"]){
   // Fresh password verification prevents accidental deletion from a stale signed-in session.
   if(password.length<1){done(@{@"error":@"invalid_credentials"});return;}
   [self http:@"/auth/v1/token?grant_type=password" method:@"POST" body:@{@"email":self.session[@"email"],@"password":password} token:nil completion:^(NSDictionary *fresh,NSString *error){
    if(error||![fresh[@"user"][@"id"] isEqual:self.session[@"user_id"]]){done(@{@"error":error?:@"invalid_credentials"});return;}
    void (^remove)(NSString *)=^(NSString *tk){[self http:@"/rest/v1/rpc/byteforce_delete_my_account" method:@"POST" body:@{} token:tk completion:^(NSDictionary *r,NSString *e){if(e){done(@{@"error":e});return;}[self forgetCache:YES];KeyWrite(@"session",nil);KeyWrite(@"pendingRecovery",nil);self.session=nil;done(@{@"deleted":@YES});}];};
    NSDictionary *f=VerifiedTOTP(fresh[@"user"]);
    if(!f){remove(fresh[@"access_token"]);return;}
    // Two-step verification on: deleting the account needs the authenticator code too.
    NSString *code=p[@"code"]?:@"";if(!ValidCode(code)){done(@{@"error":@"mfa_required"});return;}
    [self verifyCode:code factor:f[@"id"] token:fresh[@"access_token"] completion:^(NSDictionary *s2,NSString *e2){if(e2){done(@{@"error":e2});return;}remove(s2[@"access_token"]);}];
   }];return;
  }
 }];
}
@end
#endif
