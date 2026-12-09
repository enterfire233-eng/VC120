// VC120: experimental frame-rate probe / unlocker for GTA Vice City DE (iOS, LiveContainer)
//
// What it does:
//  1. Logs every CADisplayLink the game creates and every frame-rate value it asks for
//     (log file: Documents/vc120.log inside the game's data folder).
//  2. Overrides those requests with a target FPS (default 120).
//     Put a number into Documents/vc120.txt to change it. 0 = log only, no override.
//  3. Logs UIScreen.maximumFramesPerSecond after 8 seconds (should be 120 on iPhone 17).
//
// This does NOT patch the game's own internal limiter. If the game paces itself with
// its own code, the log will show it and the next step is finding that limiter in the binary.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

static NSInteger gTargetFPS = 120;   // 0 = log only
static NSObject *gLogLock;

static NSString *DocsPath(void) {
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
}

static void VCLog(NSString *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    NSLog(@"[VC120] %@", msg);

    NSString *path = [DocsPath() stringByAppendingPathComponent:@"vc120.log"];
    NSString *line = [NSString stringWithFormat:@"%@  %@\n", [NSDate date], msg];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    @synchronized (gLogLock) {
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
        if (fh) {
            [fh seekToEndOfFile];
            [fh writeData:data];
            [fh closeFile];
        } else {
            [data writeToFile:path atomically:NO];
        }
    }
}

static IMP Swap(Class cls, BOOL classMethod, SEL sel, IMP imp) {
    Method m = classMethod ? class_getClassMethod(cls, sel) : class_getInstanceMethod(cls, sel);
    if (!m) {
        VCLog(@"method not found: %@", NSStringFromSelector(sel));
        return NULL;
    }
    return method_setImplementation(m, imp);
}

static IMP orig_dlCreate;
static IMP orig_setPreferredFPS;
static IMP orig_setFrameRateRange;
static IMP orig_setFrameInterval;

static id my_dlCreate(id self, SEL _cmd, id target, SEL sel) {
    VCLog(@"displayLinkWithTarget: %@ selector: %@",
          NSStringFromClass([target class]), NSStringFromSelector(sel));
    return ((id (*)(id, SEL, id, SEL))orig_dlCreate)(self, _cmd, target, sel);
}

static void my_setPreferredFPS(id self, SEL _cmd, NSInteger fps) {
    VCLog(@"setPreferredFramesPerSecond: %ld", (long)fps);
    if (gTargetFPS > 0) fps = gTargetFPS;
    ((void (*)(id, SEL, NSInteger))orig_setPreferredFPS)(self, _cmd, fps);
}

static void my_setFrameRateRange(id self, SEL _cmd, CAFrameRateRange range) {
    VCLog(@"setPreferredFrameRateRange: min=%.0f max=%.0f preferred=%.0f",
          range.minimum, range.maximum, range.preferred);
    if (gTargetFPS > 0) {
        float t = (float)gTargetFPS;
        range = CAFrameRateRangeMake(t * 2.0f / 3.0f, t, t);
    }
    ((void (*)(id, SEL, CAFrameRateRange))orig_setFrameRateRange)(self, _cmd, range);
}

// Legacy API: log only, never overridden.
static void my_setFrameInterval(id self, SEL _cmd, NSInteger interval) {
    VCLog(@"setFrameInterval: %ld", (long)interval);
    ((void (*)(id, SEL, NSInteger))orig_setFrameInterval)(self, _cmd, interval);
}

__attribute__((constructor))
static void VC120Init(void) {
    gLogLock = [NSObject new];

    NSString *cfg = [DocsPath() stringByAppendingPathComponent:@"vc120.txt"];
    NSString *txt = [NSString stringWithContentsOfFile:cfg encoding:NSUTF8StringEncoding error:nil];
    if (txt.length) gTargetFPS = txt.integerValue;
    VCLog(@"loaded, target FPS = %ld (0 = log only)", (long)gTargetFPS);

    Class dl = [CADisplayLink class];
    orig_dlCreate          = Swap(dl, YES, @selector(displayLinkWithTarget:selector:), (IMP)my_dlCreate);
    orig_setPreferredFPS   = Swap(dl, NO,  @selector(setPreferredFramesPerSecond:),    (IMP)my_setPreferredFPS);
    orig_setFrameRateRange = Swap(dl, NO,  @selector(setPreferredFrameRateRange:),     (IMP)my_setFrameRateRange);
    orig_setFrameInterval  = Swap(dl, NO,  @selector(setFrameInterval:),               (IMP)my_setFrameInterval);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        VCLog(@"UIScreen maximumFramesPerSecond = %ld", (long)UIScreen.mainScreen.maximumFramesPerSecond);
    });
}
