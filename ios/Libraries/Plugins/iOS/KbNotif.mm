// Bizim Telefoncu: yerel hatırlatma bildirimleri. Uzak bildirim (push) ve sunucu yok.
#import <Foundation/Foundation.h>
#import <UserNotifications/UserNotifications.h>
#include <atomic>

static std::atomic<int> gState(0);   // 0 yanıt bekleniyor, 1 izin var, 2 izin yok

static NSString *Str(const char *s) { return s ? ([NSString stringWithUTF8String:s] ?: @"") : @""; }

extern "C" int KbNotif_State(void) { return gState.load(); }

// İzin daha önce reddedildiyse sistem pencere göstermeden "yok" yanıtı verir.
extern "C" void KbNotif_Request(void)
{
    gState = 0;
    [UNUserNotificationCenter.currentNotificationCenter
        requestAuthorizationWithOptions:(UNAuthorizationOptionAlert | UNAuthorizationOptionSound)
                      completionHandler:^(BOOL granted, NSError *error) { gState = granted ? 1 : 2; }];
}

extern "C" void KbNotif_Schedule(const char *ident, const char *title, const char *body, double seconds)
{
    if (seconds < 1) return;
    UNMutableNotificationContent *c = [[UNMutableNotificationContent alloc] init];
    c.title = Str(title);
    c.body = Str(body);
    c.sound = UNNotificationSound.defaultSound;
    UNTimeIntervalNotificationTrigger *t = [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:seconds repeats:NO];
    [UNUserNotificationCenter.currentNotificationCenter
        addNotificationRequest:[UNNotificationRequest requestWithIdentifier:Str(ident) content:c trigger:t]
         withCompletionHandler:nil];
}

extern "C" void KbNotif_Clear(void)
{
    UNUserNotificationCenter *c = UNUserNotificationCenter.currentNotificationCenter;
    [c removeAllPendingNotificationRequests];
    [c removeAllDeliveredNotifications];
}
