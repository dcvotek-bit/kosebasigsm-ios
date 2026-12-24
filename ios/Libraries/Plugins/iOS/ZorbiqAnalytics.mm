// ZORBIQ Games ortak Google Analytics (Firebase) köprüsü. Ana kopya: lockie/Tools/firebase.
// Pod yoksa (kimlik dosyası konmadan alınan derleme) boş işlevlere dönüşür.
// Rıza: AB/İngiltere'de UMP formunda "cihazda bilgi saklama" (TCF amaç 1) ve Google (satıcı 755) onaylanmadıkça hiçbir olay gönderilmez.
#import <Foundation/Foundation.h>

#if __has_include(<FirebaseAnalytics/FirebaseAnalytics.h>)
#import <FirebaseCore/FirebaseCore.h>
#import <FirebaseAnalytics/FirebaseAnalytics.h>
#import <UserMessagingPlatform/UserMessagingPlatform.h>

static BOOL zaReady = NO, zaDecided = NO, zaAllowed = NO;
static NSMutableArray<NSArray *> *zaQueue;

static void ZADecide(void)
{
    if (!zaReady) return;
    UMPConsentStatus st = UMPConsentInformation.sharedInstance.consentStatus;
    if (st == UMPConsentStatusUnknown || st == UMPConsentStatusRequired) return;    // form henüz yanıtlanmadı
    BOOL ok = YES;
    if (st == UMPConsentStatusObtained) {
        NSString *p = [NSUserDefaults.standardUserDefaults stringForKey:@"IABTCF_PurposeConsents"];
        NSString *v = [NSUserDefaults.standardUserDefaults stringForKey:@"IABTCF_VendorConsents"];
        ok = p.length > 0 && [p characterAtIndex:0] == '1' && v.length > 754 && [v characterAtIndex:754] == '1';
    }
    if (!zaDecided || ok != zaAllowed) {
        [FIRAnalytics setConsent:@{FIRConsentTypeAnalyticsStorage: ok ? FIRConsentStatusGranted : FIRConsentStatusDenied}];
        [FIRAnalytics setAnalyticsCollectionEnabled:ok];
    }
    zaDecided = YES; zaAllowed = ok;
    [NSNotificationCenter.defaultCenter postNotificationName:@"ZorbiqConsent" object:@(ok)];   // çökme kaydı da aynı rızaya bakar
    if (ok) for (NSArray *e in zaQueue) [FIRAnalytics logEventWithName:e[0] parameters:e[1]];
    [zaQueue removeAllObjects];
}

static void ZAPoll(int left)
{
    ZADecide();
    if (zaDecided || left <= 0) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ ZAPoll(left - 1); });
}

extern "C" void ZorbiqAnalytics_Init()
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (zaReady || [NSBundle.mainBundle pathForResource:@"GoogleService-Info" ofType:@"plist"] == nil) return;
        zaQueue = [NSMutableArray new];
        [FIRApp configure];
        zaReady = YES;
        ZAPoll(40);
        // Oyuncu tercihini ayarlardan değiştirirse oyuna dönünce uygulanır
        [NSNotificationCenter.defaultCenter addObserverForName:@"UIApplicationDidBecomeActiveNotification" object:nil queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *n) { ZADecide(); }];
    });
}

extern "C" void ZorbiqAnalytics_Log(const char *name, const char *json)
{
    NSString *n = [NSString stringWithUTF8String:name ?: ""];
    NSData *d = [[NSString stringWithUTF8String:json ?: "{}"] dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *p = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] ?: @{};
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!zaReady) return;
        ZADecide();
        if (!zaDecided) { if (zaQueue.count < 50) [zaQueue addObject:@[n, p]]; return; }
        if (zaAllowed) [FIRAnalytics logEventWithName:n parameters:p];
    });
}

extern "C" void ZorbiqAnalytics_Reset() { dispatch_async(dispatch_get_main_queue(), ^{ if (zaReady) [FIRAnalytics resetAnalyticsData]; }); }

#else
extern "C" void ZorbiqAnalytics_Init() {}
extern "C" void ZorbiqAnalytics_Log(const char *name, const char *json) {}
extern "C" void ZorbiqAnalytics_Reset() {}
#endif
