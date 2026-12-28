// igpremium.m -- v3.27  MIRROR + LIMIT PROBE + PAYWALL BLOCK
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>
#include <stdio.h>
#include <stdarg.h>
#include <strings.h>

typedef struct { double x, y, w, h; } ZRect;
static ZRect ZMakeRect(double x, double y, double w, double h) {
    ZRect r; r.x = x; r.y = y; r.w = w; r.h = h; return r;
}

#define MLB 2600
static char gMBuf[MLB];
static int  gMLen;
static char gOut[3200];

static volatile int gMir;
static id gLab;
static __thread int tBusy;
static volatile int pLogN;

static void mLog(const char *fmt, ...) {
    if (gMLen > MLB - 400) {
        int cut = MLB / 2;
        memmove(gMBuf, gMBuf + cut, (size_t)(gMLen - cut));
        gMLen -= cut;
    }
    va_list ap; va_start(ap, fmt);
    int n = vsnprintf(gMBuf + gMLen, (size_t)(MLB - gMLen - 1), fmt, ap);
    va_end(ap);
    if (n > 0) gMLen += n;
}

static int ciHas(const char *s, const char *sub) {
    if (!s || !sub) return 0;
    size_t n = strlen(sub);
    if (n == 0) return 0;
    for (const char *p = s; *p; p++) if (strncasecmp(p, sub, n) == 0) return 1;
    return 0;
}

static int isSw(const char *k) {
    if (!k) return 0;
    return (ciHas(k, "switch") != 0);
}

static int isLimitKey(const char *k) {
    if (!k) return 0;
    if (ciHas(k, "cheatlimit")) return 1;
    if (ciHas(k, "cheat_limit")) return 1;
    if (ciHas(k, "limit")) return 1;
    return 0;
}

static int isVipKey(const char *k) {
    if (!k) return 0;
    if (ciHas(k, "vip")) return 1;
    if (ciHas(k, "premium")) return 1;
    if (ciHas(k, "subscribed")) return 1;
    if (ciHas(k, "granted")) return 1;
    if (ciHas(k, "ispro")) return 1;
    return 0;
}

/* ---------------- mirror ---------------- */
#define MK_MAX 140
static char mKey[MK_MAX][48];
static signed char mVal[MK_MAX];
static int  mN;

static int mFind(const char *k) {
    for (int i = 0; i < mN; i++) if (strcmp(mKey[i], k) == 0) return i;
    return -1;
}

static void mSet(const char *k, int v) {
    int i = mFind(k);
    if (i >= 0) { mVal[i] = (signed char)v; return; }
    if (mN >= MK_MAX) return;
    strncpy(mKey[mN], k, 47);
    mKey[mN][47] = 0;
    mVal[mN] = (signed char)v;
    mN++;
}

/* ---------------- defaults hooks ---------------- */
static BOOL      (*oBool)(id, SEL, id);
static NSInteger (*oInt)(id, SEL, id);
static id        (*oObj)(id, SEL, id);
static void      (*oSetB)(id, SEL, BOOL, id);
static void      (*oSetI)(id, SEL, NSInteger, id);
static void      (*oSetO)(id, SEL, id, id);
static void      (*oRem)(id, SEL, id);

static BOOL zBool(id self, SEL _cmd, id key) {
    if (!oBool) return NO;
    @try {
        if (key && [key isKindOfClass:[NSString class]]) {
            const char *k = [key UTF8String];
            if (k && isLimitKey(k)) { mLog("[L] Rb %s -> YES\n", k); return YES; }
            if (k && isVipKey(k))   { mLog("[L] Rb %s -> YES\n", k); return YES; }
            if (gMir && k && isSw(k)) {
                int i = mFind(k);
                if (i < 0 || mVal[i] < 0) {
                    mSet(k, oBool(self, _cmd, key) ? 1 : 0);
                    i = mFind(k);
                }
                if (i >= 0) return mVal[i] ? YES : NO;
            }
        }
    } @catch (NSException *e) {}
    return oBool(self, _cmd, key);
}

static NSInteger zInt(id self, SEL _cmd, id key) {
    if (!oInt) return 0;
    @try {
        if (key && [key isKindOfClass:[NSString class]]) {
            const char *k = [key UTF8String];
            if (k && isLimitKey(k)) { mLog("[L] Ri %s -> 9999\n", k); return (NSInteger)9999; }
            if (gMir && k && isSw(k)) {
                int i = mFind(k);
                if (i < 0 || mVal[i] < 0) {
                    mSet(k, (int)oInt(self, _cmd, key));
                    i = mFind(k);
                }
                if (i >= 0) return (NSInteger)mVal[i];
            }
        }
    } @catch (NSException *e) {}
    return oInt(self, _cmd, key);
}

static id zObj(id self, SEL _cmd, id key) {
    if (!oObj) return nil;
    @try {
        if (key && [key isKindOfClass:[NSString class]]) {
            const char *k = [key UTF8String];
            if (k && isLimitKey(k)) {
                mLog("[L] Ro %s -> 9999\n", k);
                return [NSNumber numberWithInteger:9999];
            }
            if (k && isVipKey(k)) {
                id old = oObj(self, _cmd, key);
                if (!old) { mLog("[L] Ro %s -> YES\n", k); return [NSNumber numberWithBool:YES]; }
                return old;
            }
            if (gMir && k && isSw(k)) {
                int i = mFind(k);
                if (i < 0 || mVal[i] < 0) {
                    id old = oObj(self, _cmd, key);
                    int b = (old && [old respondsToSelector:@selector(boolValue)]) ? ([old boolValue] ? 1 : 0) : 0;
                    mSet(k, b);
                    return old;
                }
                if (i >= 0) return [NSNumber numberWithBool:(mVal[i] ? YES : NO)];
            }
        }
    } @catch (NSException *e) {}
    return oObj(self, _cmd, key);
}

static void zSetB(id self, SEL _cmd, BOOL v, id key) {
    if (!oSetB) return;
    if (tBusy) { oSetB(self, _cmd, v, key); return; }
    @try {
        if (key && [key isKindOfClass:[NSString class]]) {
            const char *k = [key UTF8String];
            if (k && isSw(k)) {
                mSet(k, v ? 1 : 0);
                tBusy = 1;
                oSetB(self, _cmd, NO, key);
                tBusy = 0;
                return;
            }
        }
    } @catch (NSException *e) { tBusy = 0; }
    oSetB(self, _cmd, v, key);
}

static void zSetI(id self, SEL _cmd, NSInteger v, id key) {
    if (!oSetI) return;
    if (tBusy) { oSetI(self, _cmd, v, key); return; }
    @try {
        if (key && [key isKindOfClass:[NSString class]]) {
            const char *k = [key UTF8String];
            if (k && isSw(k)) {
                mSet(k, (int)v);
                tBusy = 1;
                oSetI(self, _cmd, 0, key);
                tBusy = 0;
                return;
            }
        }
    } @catch (NSException *e) { tBusy = 0; }
    oSetI(self, _cmd, v, key);
}

static void zSetO(id self, SEL _cmd, id v, id key) {
    if (!oSetO) return;
    if (tBusy) { oSetO(self, _cmd, v, key); return; }
    @try {
        if (key && [key isKindOfClass:[NSString class]]) {
            const char *k = [key UTF8String];
            if (k && isSw(k)) {
                int b = 0;
                if (v && [v respondsToSelector:@selector(boolValue)]) b = [v boolValue] ? 1 : 0;
                mSet(k, b);
                id z = nil;
                if ([v isKindOfClass:[NSString class]])     z = @"0";
                else if ([v isKindOfClass:[NSNumber class]]) z = [NSNumber numberWithBool:NO];
                if (!z) z = [NSNumber numberWithBool:NO];
                tBusy = 1;
                oSetO(self, _cmd, z, key);
                tBusy = 0;
                return;
            }
        }
    } @catch (NSException *e) { tBusy = 0; }
    oSetO(self, _cmd, v, key);
}

static void zRem(id self, SEL _cmd, id key) {
    if (oRem) oRem(self, _cmd, key);
    @try {
        if (key && [key isKindOfClass:[NSString class]]) {
            const char *k = [key UTF8String];
            if (k && isSw(k)) { int i = mFind(k); if (i >= 0) mVal[i] = 0; }
        }
    } @catch (NSException *e) {}
}

static void installDefaultsHooks(void) {
    Class c = objc_getClass("NSUserDefaults");
    if (!c) { mLog("[H] no NSUserDefaults\n"); return; }
    Method m;
    m = class_getInstanceMethod(c, sel_registerName("boolForKey:"));
    if (m) { oBool = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)zBool); }
    m = class_getInstanceMethod(c, sel_registerName("integerForKey:"));
    if (m) { oInt = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)zInt); }
    m = class_getInstanceMethod(c, sel_registerName("objectForKey:"));
    if (m) { oObj = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)zObj); }
    m = class_getInstanceMethod(c, sel_registerName("setBool:forKey:"));
    if (m) { oSetB = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)zSetB); }
    m = class_getInstanceMethod(c, sel_registerName("setInteger:forKey:"));
    if (m) { oSetI = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)zSetI); }
    m = class_getInstanceMethod(c, sel_registerName("setObject:forKey:"));
    if (m) { oSetO = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)zSetO); }
    m = class_getInstanceMethod(c, sel_registerName("removeObjectForKey:"));
    if (m) { oRem = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)zRem); }
    mLog("[H] def ok b=%d i=%d o=%d\n", oBool != 0, oInt != 0, oObj != 0);
}

/* ---------------- paywall block ---------------- */
static void (*oPres)(id, SEL, id, BOOL, id);

static int isPaywallClass(const char *cn) {
    if (!cn) return 0;
    if (ciHas(cn, "vip"))        return 1;
    if (ciHas(cn, "paywall"))    return 1;
    if (ciHas(cn, "limit"))      return 1;
    if (ciHas(cn, "embedded"))   return 1;
    if (ciHas(cn, "purchase"))   return 1;
    if (ciHas(cn, "checkout"))   return 1;
    return 0;
}

static void zPres(id self, SEL _cmd, id vc, BOOL anim, id comp) {
    const char *cn = vc ? object_getClassName(vc) : "nil";
    @try {
        if (pLogN < 30) { mLog("[P] %s\n", cn); pLogN++; }
    } @catch (NSException *e) {}
    if (isPaywallClass(cn)) {
        @try { mLog("[P] BLOCK %s\n", cn); } @catch (NSException *e) {}
        return;
    }
    if (oPres) oPres(self, _cmd, vc, anim, comp);
}

static void installVCViewHooks(void) {
    Class c = objc_getClass("UIViewController");
    if (!c) { mLog("[H] no UIViewController\n"); return; }
    Method m = class_getInstanceMethod(c, sel_registerName("presentViewController:animated:completion:"));
    if (m) {
        oPres = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)zPres);
        mLog("[H] present hook\n");
    }
}

/* ---------------- overlay ---------------- */
static id cls(const char *n) { return (id)objc_getClass(n); }
typedef id (*FInitFrame)(id, SEL, ZRect);

static id pickWin(void) {
    id app = ((id(*)(id, SEL))objc_msgSend)(cls("UIApplication"), sel_registerName("sharedApplication"));
    if (!app) return nil;
    id w = ((id(*)(id, SEL))objc_msgSend)(app, sel_registerName("keyWindow"));
    if (w) return w;
    id ws = ((id(*)(id, SEL))objc_msgSend)(app, sel_registerName("windows"));
    if (!ws) return nil;
    NSUInteger n = ((NSUInteger(*)(id, SEL))objc_msgSend)(ws, sel_registerName("count"));
    if (n == 0) return nil;
    return ((id(*)(id, SEL, NSUInteger))objc_msgSend)(ws, sel_registerName("objectAtIndex:"), (NSUInteger)0);
}

static void attachOverlay(void) {
    if (gLab) return;
    @try {
        id w = pickWin();
        if (!w) return;
        id lab = ((id(*)(id, SEL))objc_msgSend)(cls("UILabel"), sel_registerName("alloc"));
        if (!lab) return;
        ZRect r = ZMakeRect(6, 58, 350, 330);
        lab = ((FInitFrame)objc_msgSend)(lab, sel_registerName("initWithFrame:"), r);
        if (!lab) return;
        id col = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
            cls("UIColor"), sel_registerName("colorWithRed:green:blue:alpha:"), 1.0, 1.0, 1.0, 0.80);
        ((void(*)(id, SEL, id))objc_msgSend)(lab, sel_registerName("setBackgroundColor:"), col);
        id blk = ((id(*)(id, SEL))objc_msgSend)(cls("UIColor"), sel_registerName("blackColor"));
        ((void(*)(id, SEL, id))objc_msgSend)(lab, sel_registerName("setTextColor:"), blk);
        id fnt = ((id(*)(id, SEL, double))objc_msgSend)(cls("UIFont"), sel_registerName("systemFontOfSize:"), 8.5);
        ((void(*)(id, SEL, id))objc_msgSend)(lab, sel_registerName("setFont:"), fnt);
        ((void(*)(id, SEL, NSInteger))objc_msgSend)(lab, sel_registerName("setNumberOfLines:"), (NSInteger)0);
        ((void(*)(id, SEL, BOOL))objc_msgSend)(lab, sel_registerName("setUserInteractionEnabled:"), NO);
        ((void(*)(id, SEL, id))objc_msgSend)(w, sel_registerName("addSubview:"), lab);
        gLab = lab;
        mLog("[O] overlay ok\n");
    } @catch (NSException *e) { mLog("[O] fail\n"); }
}

static void beat(void) {
    @autoreleasepool {
        @try {
            int n = snprintf(gOut, sizeof(gOut), "v3.27 mir=%d sw=%d\n", gMir, mN);
            if (gMLen > 0 && n < (int)sizeof(gOut) - 8) {
                int room = (int)sizeof(gOut) - n - 2;
                int take = gMLen < room ? gMLen : room;
                memcpy(gOut + n, gMBuf, (size_t)take);
                n += take;
                gOut[n] = 0;
            }
            if (!gLab) attachOverlay();
            if (gLab) {
                NSString *s = [NSString stringWithUTF8String:gOut];
                if (s) ((void(*)(id, SEL, id))objc_msgSend)(gLab, sel_registerName("setText:"), s);
            }
        } @catch (NSException *e) {}
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ beat(); });
    }
}

/* ---------------- boot ---------------- */
__attribute__((constructor)) static void zBoot(void) {
    @try {
        installDefaultsHooks();
        installVCViewHooks();

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ beat(); });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            @autoreleasepool { gMir = 1; mLog("[!] MIR ON\n"); }
        });
    } @catch (NSException *e) {}
}
