// SPDX-License-Identifier: MIT
#import "ProbeResult.h"
#import <UIKit/UIKit.h>
#import <dispatch/dispatch.h>
#include <stdio.h>
#include <stdarg.h>

/* Main-thread diagnostic recorder only. Each checkpoint is atomically
   persisted; a truncated report without FINAL never means PASS. */
static NSURL *reportURL;
static NSMutableString *body;
static UIWindow *resultWindow;
static BOOL saveFailed;
static void TMLISave(void) {
    NSError *error = nil;
    if (!reportURL || ![body writeToURL:reportURL atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
        saveFailed = YES;
        NSLog(@"TMLI: could not save local diagnostics: %@", error.localizedDescription);
    }
}
void TMLIProbeLine(const char *format, ...) {
    if (!body || !format) return;
    @autoreleasepool {
        char line[2048]; va_list args;
        va_start(args, format); vsnprintf(line, sizeof(line), format, args); va_end(args);
        NSString *message = [NSString stringWithUTF8String:line];
        [body appendFormat:@"%@\n", message ? message : @"[unreadable log]"];
        TMLISave();
    }
}
void TMLIProbeBegin(void) {
    @autoreleasepool {
        NSString *name = [NSString stringWithFormat:@"graphics-probe-%@.txt", NSUUID.UUID.UUIDString];
        NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        reportURL = [documents URLByAppendingPathComponent:name];
        body = [NSMutableString stringWithString:@"NATIVE GRAPHICS DIAGNOSTIC / NOT TERRARIA\n"];
        TMLIProbeLine("SDL main entered; status=STARTED (not a pass)");
        [body appendFormat:@"Started: %@; OS: %@ %@\n", [NSDate date], UIDevice.currentDevice.systemName, UIDevice.currentDevice.systemVersion];
        TMLISave();
    }
}
void TMLIProbeFinish(int passed, const char *stage, int swaps, int readbacks, unsigned errors) {
    @autoreleasepool {
        TMLIProbeLine("FINAL %s; stage=%s; swap calls=%d; exact RGB readbacks=%d/3; FNA3D errors=%u",
                      passed ? "RGB READBACK PASS" : "FAIL", stage, swaps, readbacks, errors);
        TMLIProbeLine("Swap requests and pixel reads do not prove a visible display. No game or JIT was tested.");
        /* Queue to the ordinary main run loop after SDL releases its view. */
        dispatch_async(dispatch_get_main_queue(), ^{
            UIWindowScene *primary = nil;
            for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                if ([scene isKindOfClass:UIWindowScene.class] && [scene.session.role isEqualToString:UIWindowSceneSessionRoleApplication]) {
                    primary = (UIWindowScene *)scene; break;
                }
            }
            if (!primary) return; /* The on-disk report remains available. */
            resultWindow = [[UIWindow alloc] initWithWindowScene:primary];
            UIViewController *view = [UIViewController new];
            view.view.backgroundColor = UIColor.systemBackgroundColor;
            UITextView *txt = [UITextView new];
            txt.editable = NO; txt.selectable = YES;
            txt.adjustsFontForContentSizeCategory = YES;
            txt.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
            txt.translatesAutoresizingMaskIntoConstraints = NO;
            NSString *location = saveFailed ? @"Could not confirm saving the local report." :
                [NSString stringWithFormat:@"Files > On My iPhone > this app > %@", reportURL.lastPathComponent];
            txt.text = [NSString stringWithFormat:@"%@\n%@\n\n%@", passed ? @"RGB readback passed (not a game)" : @"Graphics diagnostic failed", location, body];
            [view.view addSubview:txt];
            UILayoutGuide *safe = view.view.safeAreaLayoutGuide;
            [NSLayoutConstraint activateConstraints:@[[txt.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
                [txt.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
                [txt.topAnchor constraintEqualToAnchor:safe.topAnchor],
                [txt.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor]]];
            resultWindow.rootViewController = view;
            [resultWindow makeKeyAndVisible];
        });
    }
}
