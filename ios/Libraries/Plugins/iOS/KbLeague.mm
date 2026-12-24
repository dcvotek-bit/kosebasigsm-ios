// Köşe Başı GSM: Game Center haftalık tablosu (sunucu yok). Oyuncunun ili puanın "context" alanında, il listesindeki sırasıyla gider.
#import <GameKit/GameKit.h>

extern "C" void UnitySendMessage(const char *obj, const char *method, const char *msg);
extern "C" UIViewController *UnityGetGLViewController(void);
static const char *kObj = "KoseBasiNative";
static BOOL kbHandler = NO, kbWaiting = NO;   // kbWaiting: giriş sürüyor, ikinci istek aynı yanıtı bekler
static UIViewController *kbPending;

static void KbTell(const char *method, NSString *s) { dispatch_async(dispatch_get_main_queue(), ^{ UnitySendMessage(kObj, method, s.UTF8String); }); }
static void KbAuthDone(BOOL ok) { kbWaiting = NO; KbTell("OnLeagueAuth", ok ? @"1" : @"0"); }

extern "C" void KbLeagueAuth(void)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (GKLocalPlayer.localPlayer.isAuthenticated) { KbAuthDone(YES); return; }
        if (kbHandler) {   // işleyici bir kez kurulur; kapatılan giriş penceresi yeniden gösterilebilir
            if (kbWaiting && kbPending == nil) return;
            if (kbPending != nil && UnityGetGLViewController().presentedViewController == kbPending) return;
            if (kbPending != nil && UnityGetGLViewController().presentedViewController == nil) [UnityGetGLViewController() presentViewController:kbPending animated:YES completion:nil];
            else KbAuthDone(NO);
            return;
        }
        kbHandler = YES; kbWaiting = YES;
        GKLocalPlayer.localPlayer.authenticateHandler = ^(UIViewController *vc, NSError *e) {
            if (vc != nil) { kbPending = vc; [UnityGetGLViewController() presentViewController:vc animated:YES completion:nil]; return; }
            kbPending = nil; GKAccessPoint.shared.active = NO; KbAuthDone(GKLocalPlayer.localPlayer.isAuthenticated);
        };
    });
}

extern "C" void KbLeagueSubmit(const char *board, int score, int city, double weekStart)
{
    NSString *b = [NSString stringWithUTF8String:board ?: ""];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!GKLocalPlayer.localPlayer.isAuthenticated) { KbTell("OnLeagueSent", @"0"); return; }
        // Telefonun saati yanlışsa eski puan yeni haftaya gitmesin: tablonun başladığı hafta sorulur.
        [GKLeaderboard loadLeaderboardsWithIDs:@[b] completionHandler:^(NSArray<GKLeaderboard *> *list, NSError *le) {
            GKLeaderboard *lb = list.firstObject; NSDate *start = lb.startDate;
            if (lb == nil || (start != nil && fabs(start.timeIntervalSince1970 - weekStart) > 2 * 86400)) { KbTell("OnLeagueSent", @"0"); return; }
            [lb submitScore:score context:(NSUInteger)MAX(0, city) player:GKLocalPlayer.localPlayer completionHandler:^(NSError *e) {
                KbTell("OnLeagueSent", e == nil ? @"1" : @"0");
            }];
        }];
    });
}

static NSDictionary *KbRow(GKLeaderboardEntry *e)
{
    BOOL me = [e.player.gamePlayerID isEqualToString:GKLocalPlayer.localPlayer.gamePlayerID];
    return @{ @"rank": @(e.rank), @"score": @(e.score), @"city": @(e.context), @"name": e.player.displayName ?: @"", @"me": @(me) };
}

static void KbRows(GKLeaderboard *lb, NSInteger from, NSInteger max, NSMutableArray *rows, NSString *tag)
{
    [lb loadEntriesForPlayerScope:GKLeaderboardPlayerScopeGlobal timeScope:GKLeaderboardTimeScopeAllTime range:NSMakeRange(from, 100)
                completionHandler:^(GKLeaderboardEntry *mine, NSArray<GKLeaderboardEntry *> *list, NSInteger total, NSError *e) {
        for (GKLeaderboardEntry *x in list) [rows addObject:KbRow(x)];
        if (e == nil && list.count == 100 && from + 100 <= max && from + 100 <= total) { KbRows(lb, from + 100, max, rows, tag); return; }
        if (e != nil && rows.count == 0) { KbTell("OnLeagueRows", @""); return; }
        NSMutableDictionary *d = [@{ @"rows": rows, @"total": @(total) } mutableCopy];
        if (mine != nil) { d[@"mine"] = KbRow(mine); d[@"hasMine"] = @YES; }
        NSData *j = [NSJSONSerialization dataWithJSONObject:d options:0 error:nil];
        NSString *s = j == nil ? @"" : [[NSString alloc] initWithData:j encoding:NSUTF8StringEncoding];
        KbTell("OnLeagueRows", s);
    }];
}

extern "C" void KbLeagueLoad(const char *board)
{
    NSString *b = [NSString stringWithUTF8String:board ?: ""];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!GKLocalPlayer.localPlayer.isAuthenticated) { KbTell("OnLeagueRows", @""); return; }
        [GKLeaderboard loadLeaderboardsWithIDs:@[b] completionHandler:^(NSArray<GKLeaderboard *> *list, NSError *e) {
            if (list.firstObject == nil) { KbTell("OnLeagueRows", @""); return; }
            KbRows(list.firstObject, 1, 300, [NSMutableArray new], b);
        }];
    });
}
