// Köşe Başı GSM: titreşim ve App Store puanlama penceresi.
#import <UIKit/UIKit.h>
#import <StoreKit/StoreKit.h>

// 0 hafif, 1 orta, 2 başarı, 3 uyarı
extern "C" void KbHaptic(int kind)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (kind >= 2) {
            UINotificationFeedbackGenerator *g = [[UINotificationFeedbackGenerator alloc] init];
            [g notificationOccurred:(kind == 2 ? UINotificationFeedbackTypeSuccess : UINotificationFeedbackTypeWarning)];
        } else {
            UIImpactFeedbackGenerator *g = [[UIImpactFeedbackGenerator alloc]
                initWithStyle:(kind == 1 ? UIImpactFeedbackStyleMedium : UIImpactFeedbackStyleLight)];
            [g impactOccurred];
        }
    });
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
extern "C" void KbRequestReview(void)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if (s.activationState != UISceneActivationStateForegroundActive || ![s isKindOfClass:[UIWindowScene class]]) continue;
            [SKStoreReviewController requestReviewInScene:(UIWindowScene *)s];
            return;
        }
    });
}
#pragma clang diagnostic pop
