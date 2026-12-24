// Köşe Başı GSM uygulama içi satın alma (StoreKit): kalıcı haklar ve para paketleri.
// Unity tarafı: KoseBasi.Platform.StoreService. Mesajlar Android köprüsüyle aynıdır:
//   OnStorePrice "ürün|yerel fiyat|sayı", OnStorePurchased "ürün|işlem anahtarı", OnStoreFailed "neden", OnStoreRestoreDone "adet".
// İşlem ancak Unity hakkı diske kaydedip KbStore_Finish çağırınca bitirilir; çağrılmazsa Apple sonraki açılışta yeniden gönderir.
#import <Foundation/Foundation.h>
#import <StoreKit/StoreKit.h>

extern "C" void UnitySendMessage(const char *obj, const char *method, const char *msg);

static void KbStoreSend(NSString *method, NSString *msg)
{
    UnitySendMessage("KoseBasiNative", [method UTF8String], [(msg ?: @"") UTF8String]);
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

@interface KbStoreBridge : NSObject <SKProductsRequestDelegate, SKPaymentTransactionObserver>
@property (nonatomic, copy) NSSet<NSString *> *ids;
@property (nonatomic, strong) NSMutableDictionary<NSString *, SKProduct *> *products;
@property (nonatomic, strong) NSMutableDictionary<NSString *, SKPaymentTransaction *> *open;
@property (nonatomic, strong) NSMutableSet<NSString *> *restored;
@property (nonatomic, strong) SKProductsRequest *request;
@property (nonatomic, copy) NSString *buyWhenLoaded;
@property (nonatomic, assign) int nextToken;
@property (nonatomic, assign) int retry;
@end

@implementation KbStoreBridge

+ (instancetype)shared
{
    static KbStoreBridge *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [KbStoreBridge new]; });
    return s;
}

- (void)start:(NSString *)list
{
    if (self.ids != nil) return;
    self.ids = [NSSet setWithArray:[list componentsSeparatedByString:@","]];
    self.products = [NSMutableDictionary new];
    self.open = [NSMutableDictionary new];
    self.restored = [NSMutableSet new];
    [[SKPaymentQueue defaultQueue] addTransactionObserver:self];
    [self requestProducts];
}

- (void)requestProducts
{
    if (self.request != nil) return;
    self.request = [[SKProductsRequest alloc] initWithProductIdentifiers:self.ids];
    self.request.delegate = self;
    [self.request start];
}

- (void)failWaitingBuy
{
    if (self.buyWhenLoaded == nil) return;
    self.buyWhenLoaded = nil;
    KbStoreSend(@"OnStoreFailed", @"unavailable");
}

- (void)productsRequest:(SKProductsRequest *)request didReceiveResponse:(SKProductsResponse *)response
{
    dispatch_async(dispatch_get_main_queue(), ^{
        self.request = nil;
        for (SKProduct *p in response.products) {
            self.products[p.productIdentifier] = p;
            NSNumberFormatter *f = [[NSNumberFormatter alloc] init];
            f.numberStyle = NSNumberFormatterCurrencyStyle;
            f.locale = p.priceLocale;
            KbStoreSend(@"OnStorePrice", [NSString stringWithFormat:@"%@|%@|%@", p.productIdentifier, [f stringFromNumber:p.price], p.price.stringValue]);
        }
        NSString *want = self.buyWhenLoaded;
        if (want != nil && self.products[want] != nil) { self.buyWhenLoaded = nil; [self buy:want]; }
        else [self failWaitingBuy];
    });
}

- (void)request:(SKRequest *)request didFailWithError:(NSError *)error
{
    dispatch_async(dispatch_get_main_queue(), ^{
        self.request = nil;
        [self failWaitingBuy];
        // İnternet yokken açıldıysa fiyatlar sonradan gelsin
        if (self.retry >= 5) return;
        int delay = 15 << self.retry;
        self.retry++;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (self.products.count == 0) [self requestProducts];
        });
    });
}

- (void)buy:(NSString *)pid
{
    if (![SKPaymentQueue canMakePayments]) { KbStoreSend(@"OnStoreFailed", @"disabled"); return; }
    SKProduct *p = self.products[pid];
    if (p == nil) { self.buyWhenLoaded = pid; [self requestProducts]; return; }
    [[SKPaymentQueue defaultQueue] addPayment:[SKPayment paymentWithProduct:p]];
}

- (void)restore
{
    [self.restored removeAllObjects];
    [[SKPaymentQueue defaultQueue] restoreCompletedTransactions];
}

- (void)finish:(NSString *)token
{
    SKPaymentTransaction *t = self.open[token];
    if (t == nil) return;
    [self.open removeObjectForKey:token];
    [[SKPaymentQueue defaultQueue] finishTransaction:t];
}

- (void)paymentQueue:(SKPaymentQueue *)queue updatedTransactions:(NSArray<SKPaymentTransaction *> *)transactions
{
    for (SKPaymentTransaction *t in transactions) {
        NSString *pid = t.payment.productIdentifier;
        switch (t.transactionState) {
            case SKPaymentTransactionStatePurchased:
            case SKPaymentTransactionStateRestored: {
                // Kalıcı işlem numarası: uygulama kapanıp işlem yeniden gelirse oyun aynı para paketini iki kez vermez.
                NSString *token = t.transactionIdentifier.length > 0 ? t.transactionIdentifier : [NSString stringWithFormat:@"t%d", ++self.nextToken];
                self.open[token] = t;
                if ([self.ids containsObject:pid]) [self.restored addObject:pid];
                KbStoreSend(@"OnStorePurchased", [NSString stringWithFormat:@"%@|%@", pid, token]);
                break;
            }
            case SKPaymentTransactionStateDeferred:      // "Satın Almayı Sor": onay gelince Purchased olarak yeniden gelir
                KbStoreSend(@"OnStoreFailed", @"pending");
                break;
            case SKPaymentTransactionStateFailed:
                KbStoreSend(@"OnStoreFailed", t.error.code == SKErrorPaymentCancelled ? @"cancelled" : @"error");
                [queue finishTransaction:t];
                break;
            default:
                break;
        }
    }
}

- (void)paymentQueueRestoreCompletedTransactionsFinished:(SKPaymentQueue *)queue
{
    KbStoreSend(@"OnStoreRestoreDone", [NSString stringWithFormat:@"%d", (int)self.restored.count]);
}

- (void)paymentQueue:(SKPaymentQueue *)queue restoreCompletedTransactionsFailedWithError:(NSError *)error
{
    KbStoreSend(@"OnStoreRestoreDone", @"-1");
}

@end

#pragma clang diagnostic pop

extern "C" {

void KbStore_Init(const char *productIds)
{
    NSString *s = [NSString stringWithUTF8String:productIds ?: ""];
    dispatch_async(dispatch_get_main_queue(), ^{ [[KbStoreBridge shared] start:s]; });
}

void KbStore_Buy(const char *productId)
{
    NSString *s = [NSString stringWithUTF8String:productId ?: ""];
    dispatch_async(dispatch_get_main_queue(), ^{ [[KbStoreBridge shared] buy:s]; });
}

void KbStore_Restore(void) { dispatch_async(dispatch_get_main_queue(), ^{ [[KbStoreBridge shared] restore]; }); }

void KbStore_Finish(const char *token)
{
    NSString *s = [NSString stringWithUTF8String:token ?: ""];
    dispatch_async(dispatch_get_main_queue(), ^{ [[KbStoreBridge shared] finish:s]; });
}

}
