// Köşe Başı GSM: Firebase Crashlytics köprüsü. Pod yoksa boş işlevlere dönüşür.
// Çökme kaydı Crashlytics tarafından kendiliğinden tutulur; buradan yalnız C# hataları ve sahne bilgisi eklenir. Oyuncunun yazdığı metin gönderilmez.
#import <Foundation/Foundation.h>

#if __has_include(<FirebaseCrashlytics/FirebaseCrashlytics.h>)
#import <FirebaseCore/FirebaseCore.h>
#import <FirebaseCrashlytics/FirebaseCrashlytics.h>

@interface KbCrashConsent : NSObject @end
@implementation KbCrashConsent
+ (void)load
{
    [NSNotificationCenter.defaultCenter addObserverForName:@"ZorbiqConsent" object:nil queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *n) { [FIRCrashlytics.crashlytics setCrashlyticsCollectionEnabled:[n.object boolValue]]; }];
}
@end

extern "C" void KbCrashError(const char *name, const char *stack)
{
    NSString *n = [NSString stringWithUTF8String:name ?: ""], *s = [NSString stringWithUTF8String:stack ?: ""];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (FIRApp.defaultApp == nil) return;
        FIRExceptionModel *m = [FIRExceptionModel exceptionModelWithName:n reason:@"C#"];
        NSMutableArray *f = [NSMutableArray new];
        for (NSString *line in [s componentsSeparatedByString:@"\n"]) if (line.length > 0 && f.count < 20) [f addObject:[FIRStackFrame stackFrameWithSymbol:line file:@"" line:0]];
        m.stackTrace = f; [FIRCrashlytics.crashlytics recordExceptionModel:m];
    });
}
extern "C" void KbCrashKey(const char *key, const char *value)
{
    NSString *k = [NSString stringWithUTF8String:key ?: ""], *v = [NSString stringWithUTF8String:value ?: ""];
    dispatch_async(dispatch_get_main_queue(), ^{ if (FIRApp.defaultApp != nil) [FIRCrashlytics.crashlytics setCustomValue:v forKey:k]; });
}
#else
extern "C" void KbCrashError(const char *name, const char *stack) {}
extern "C" void KbCrashKey(const char *key, const char *value) {}
#endif
