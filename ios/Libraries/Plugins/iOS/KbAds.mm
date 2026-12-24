// Köşe Başı GSM reklam köprüsü: Google Mobile Ads (AdMob) + UMP rıza formu + App Tracking Transparency.
// Pod'lar (Google-Mobile-Ads-SDK, GoogleUserMessagingPlatform) IosBuild'in yazdığı Podfile ile CI'da kurulur.
// Sıra: UMP rıza formu → ATT izni → SDK başlat → yükle (artan aralıkla yeniden dener). İzin verilmese de oyun ve reklam akışı sürer.
// Unity tarafı: KoseBasi.Platform.AdsService. Sonuçlar UnitySendMessage ile "KoseBasiNative" nesnesine gelir.
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <GoogleMobileAds/GoogleMobileAds.h>
#import <UserMessagingPlatform/UserMessagingPlatform.h>
#import <AppTrackingTransparency/AppTrackingTransparency.h>

extern "C" void UnitySendMessage(const char *obj, const char *method, const char *msg);
extern "C" UIViewController *UnityGetGLViewController(void);

static NSString *const kReceiver = @"KoseBasiNative";

static void KbSend(NSString *method, NSString *msg)
{
    UnitySendMessage([kReceiver UTF8String], [method UTF8String], [(msg ?: @"") UTF8String]);
}

@interface KbAdsBridge : NSObject <GADFullScreenContentDelegate>
@property (nonatomic, copy) NSString *rewardedId;
@property (nonatomic, copy) NSString *interstitialId;
@property (nonatomic, strong) GADRewardedAd *rewarded;
@property (nonatomic, strong) GADInterstitialAd *interstitial;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, assign) BOOL asking;
@property (nonatomic, assign) BOOL observing;
@property (nonatomic, assign) CFTimeInterval rewardedAt;
@property (nonatomic, assign) CFTimeInterval interstitialAt;
@property (nonatomic, assign) BOOL loadingRewarded;
@property (nonatomic, assign) BOOL loadingInterstitial;
@property (nonatomic, assign) BOOL earned;
@property (nonatomic, assign) int rewardedRetry;
@property (nonatomic, assign) int interstitialRetry;
@end

@implementation KbAdsBridge

+ (instancetype)shared
{
    static KbAdsBridge *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [KbAdsBridge new]; });
    return s;
}

- (void)begin
{
    if (!self.observing) {
        self.observing = YES;
        // İlk açılışta internet yoksa rıza bilgisi alınamaz: oyuna her dönüşte, başlayana dek yeniden denenir
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *n) { if (!self.started && !self.asking) [self begin]; }];
    }
    self.asking = YES;
    // 1) AB/İngiltere kullanıcıları için Google rıza formu (gerekmiyorsa hiçbir şey göstermez)
    UMPRequestParameters *params = [[UMPRequestParameters alloc] init];
    params.tagForUnderAgeOfConsent = NO;
    [UMPConsentInformation.sharedInstance requestConsentInfoUpdateWithParameters:params completionHandler:^(NSError *_Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [UMPConsentForm loadAndPresentIfRequiredFromViewController:UnityGetGLViewController() completionHandler:^(NSError *_Nullable formError) {
                dispatch_async(dispatch_get_main_queue(), ^{ self.asking = NO; [self afterConsent]; });
            }];
        });
    }];
    // Önceki oturumdan rıza varsa beklemeden başla
    if (UMPConsentInformation.sharedInstance.canRequestAds) [self afterConsent];
}

- (void)afterConsent
{
    KbSend(@"OnAdsPrivacy", UMPConsentInformation.sharedInstance.privacyOptionsRequirementStatus == UMPPrivacyOptionsRequirementStatusRequired ? @"1" : @"0");
    if (self.started || !UMPConsentInformation.sharedInstance.canRequestAds) return;
    self.started = YES;

    // 2) iOS izleme izni (yalnızca bir kez sorulur), ardından SDK
    void (^startSdk)(void) = ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            // 13+ oyun: reklam içeriği en çok PG
            GADMobileAds.sharedInstance.requestConfiguration.maxAdContentRating = GADMaxAdContentRatingParentalGuidance;
            [GADMobileAds.sharedInstance startWithCompletionHandler:^(GADInitializationStatus *status) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    KbSend(@"OnAdsStarted", @"");
                    [self loadRewarded];
                    [self loadInterstitial];
                });
            }];
        });
    };
    if (@available(iOS 14.5, *)) {
        if (ATTrackingManager.trackingAuthorizationStatus == ATTrackingManagerAuthorizationStatusNotDetermined) {
            [self askTracking:startSdk];
            return;
        }
    }
    startSdk();
}

/// ATT penceresi yalnız uygulama etkinken çıkar (yoksa iOS sessizce atlar): etkin olana dek beklenir.
- (void)askTracking:(void (^)(void))then API_AVAILABLE(ios(14.5))
{
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) { [self askTracking:then]; return; }
        [ATTrackingManager requestTrackingAuthorizationWithCompletionHandler:^(ATTrackingManagerAuthorizationStatus st) { then(); }];
    });
}

/// Google'ın yüklenmiş reklamı 1 saat geçerlidir: eskiyen atılır, yenisi istenir.
- (void)dropExpired
{
    CFTimeInterval now = CACurrentMediaTime();
    if (self.rewarded != nil && now - self.rewardedAt > 55 * 60) { self.rewarded = nil; [self loadRewarded]; }
    if (self.interstitial != nil && now - self.interstitialAt > 55 * 60) { self.interstitial = nil; [self loadInterstitial]; }
}

- (void)loadRewarded
{
    if (self.rewarded != nil || self.loadingRewarded || self.rewardedId.length == 0) return;
    self.loadingRewarded = YES;
    [GADRewardedAd loadWithAdUnitID:self.rewardedId request:[GADRequest request] completionHandler:^(GADRewardedAd *ad, NSError *error) {
        self.loadingRewarded = NO;
        if (error != nil || ad == nil) {
            int delay = MIN(120, 8 << MIN(self.rewardedRetry, 4));
            self.rewardedRetry++;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self loadRewarded]; });
            return;
        }
        self.rewardedRetry = 0;
        ad.fullScreenContentDelegate = self;
        self.rewarded = ad;
        self.rewardedAt = CACurrentMediaTime();
    }];
}

- (void)loadInterstitial
{
    if (self.interstitial != nil || self.loadingInterstitial || self.interstitialId.length == 0) return;
    self.loadingInterstitial = YES;
    [GADInterstitialAd loadWithAdUnitID:self.interstitialId request:[GADRequest request] completionHandler:^(GADInterstitialAd *ad, NSError *error) {
        self.loadingInterstitial = NO;
        if (error != nil || ad == nil) {
            int delay = MIN(120, 8 << MIN(self.interstitialRetry, 4));
            self.interstitialRetry++;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self loadInterstitial]; });
            return;
        }
        self.interstitialRetry = 0;
        ad.fullScreenContentDelegate = self;
        self.interstitial = ad;
        self.interstitialAt = CACurrentMediaTime();
    }];
}

- (BOOL)showRewarded
{
    GADRewardedAd *ad = self.rewarded;
    if (ad == nil) return NO;
    self.earned = NO;
    [ad presentFromRootViewController:UnityGetGLViewController() userDidEarnRewardHandler:^{ self.earned = YES; }];
    return YES;
}

- (BOOL)showInterstitial
{
    GADInterstitialAd *ad = self.interstitial;
    if (ad == nil) return NO;
    [ad presentFromRootViewController:UnityGetGLViewController()];
    return YES;
}

- (void)finished:(id<GADFullScreenPresentingAd>)ad
{
    if (ad == self.rewarded) {
        self.rewarded = nil;
        KbSend(@"OnRewardedClosed", self.earned ? @"1" : @"0");
        self.earned = NO;
        [self loadRewarded];
    } else if (ad == self.interstitial) {
        self.interstitial = nil;
        KbSend(@"OnInterstitialClosed", @"");
        [self loadInterstitial];
    }
}

- (void)adDidDismissFullScreenContent:(id<GADFullScreenPresentingAd>)ad { [self finished:ad]; }
- (void)ad:(id<GADFullScreenPresentingAd>)ad didFailToPresentFullScreenContentWithError:(NSError *)error { [self finished:ad]; }

@end

extern "C" {

void KbAds_Init(const char *rewardedId, const char *interstitialId)
{
    NSString *r = [NSString stringWithUTF8String:rewardedId ?: ""];
    NSString *i = [NSString stringWithUTF8String:interstitialId ?: ""];
    dispatch_async(dispatch_get_main_queue(), ^{
        KbAdsBridge *b = [KbAdsBridge shared];
        b.rewardedId = r;
        b.interstitialId = i;
        [b begin];
    });
}

bool KbAds_RewardedReady(void) { [[KbAdsBridge shared] dropExpired]; return [KbAdsBridge shared].rewarded != nil; }
bool KbAds_InterstitialReady(void) { [[KbAdsBridge shared] dropExpired]; return [KbAdsBridge shared].interstitial != nil; }

void KbAds_ShowRewarded(void)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![[KbAdsBridge shared] showRewarded]) KbSend(@"OnRewardedClosed", @"0");
    });
}

void KbAds_ShowInterstitial(void)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![[KbAdsBridge shared] showInterstitial]) KbSend(@"OnInterstitialClosed", @"");
    });
}

void KbAds_ShowPrivacyOptions(void)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        [UMPConsentForm presentPrivacyOptionsFormFromViewController:UnityGetGLViewController() completionHandler:^(NSError *_Nullable formError) {
            dispatch_async(dispatch_get_main_queue(), ^{ [[KbAdsBridge shared] afterConsent]; });
        }];
    });
}

}
