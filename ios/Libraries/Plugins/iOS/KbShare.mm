// Köşe Başı GSM: paylaşım penceresi ve telefonun ısı durumu.
#import <UIKit/UIKit.h>

extern "C" UIViewController *UnityGetGLViewController(void);

extern "C" void KbShareImage(const char *path, const char *text)
{
    NSString *p = [NSString stringWithUTF8String:path ?: ""], *t = [NSString stringWithUTF8String:text ?: ""];
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = UnityGetGLViewController(); UIImage *im = [UIImage imageWithContentsOfFile:p];
        if (top == nil || im == nil || top.presentedViewController != nil) return;
        UIActivityViewController *a = [[UIActivityViewController alloc] initWithActivityItems:@[im, t] applicationActivities:nil];
        // iPad uyumluluk kipinde pencere bir noktaya bağlanmak zorunda, yoksa uygulama kapanır
        a.popoverPresentationController.sourceView = top.view;
        a.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(top.view.bounds), CGRectGetMidY(top.view.bounds), 1, 1);
        a.popoverPresentationController.permittedArrowDirections = 0;
        [top presentViewController:a animated:YES completion:nil];
    });
}

// 0 normal, 1 ılık, 2 sıcak, 3 çok sıcak
extern "C" int KbThermal(void) { return (int)NSProcessInfo.processInfo.thermalState; }
