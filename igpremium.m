// igpremium.m -- v3.26  MIRROR only, crash-hardened
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>
#include <stdio.h>
#include <stdarg.h>

typedef struct { double x, y, w, h; } ZRect;
static ZRect ZMakeRect(double x, double y, double w, double h) {
    ZRect r; r.x = x; r.y = y; r.w = w; r.h = h; return r;
}

#define MLB 2400
static char gMBuf[MLB];
static int  gMLen;
static char gOut[3000];

static volatile int gMir;
static volatile int gDbg;

static id gLab;
static __thread int tBusy;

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

static int isSw(const char *k) {
    if (!k) return 0;
    return (strstr(k, "switch") != NULL || strstr(k, "Switch") != NULL);
}

/* ---------------- mirror ---------------- */
#define MK_MAX 140
static char mKey[MK_MAX][48];
static signed char mVal[MK_MAX];   /* -1 = 未初始化 */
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

/* ---------------- hooks ---------------- */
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
        if (gMir && key && [key isKindOfClass:[NSString class]]) {
            const char *k = [key UTF8String];
            if (k && isSw(k)) {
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
        if (gMir && key && [key isKindOfClass:[NSString class]]) {
            const char *k = [key UTF8String];
            if (k && isSw(k)) {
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
        if (gMir && key && [key isKindOfClass:[NSString class]]) {
            const char *k = [key UTF8String];
            if (k && isSw(k)) {
                int i = mFind(k);
                if (i < 0 || mVal[i] < 0) {
                    id old = oObj(self, _cmd, key);
                    int b = (old && [old respondsToSelector:@selector(boolValue)]) ? ([old boolValue] ? 1 : 0) : 0;
                    mSet(k, b);
                    return old;          /* 第一次原样返回原对象，不改类型 */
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
                oSetB(self, _cmd, NO, key);     /* 磁盘恒 0 */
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
                if ([v isKindOfClass:[NSString class]])      z = @"0";
                else if ([v isKindOfClass:[NSNumber class]])  z = [NSNumber numberWithBool:NO];
                if (!z) z = [NSNumber numberWithBool:NO];
                tBusy = 1;
                oSetO(self, _cmd, z, key);      /* 保持原类型，只把值压成 0 */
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

static void installHooks(void) {
    Class c = objc_getClass("NSUserDefaults");
    if (!c) return;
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
}

/* ---------------- key watch (只记键名，绝不取值) ---------------- */
#define SK_MAX 160
static char sKey[SK_MAX][40];
static int  sN;

static int sHas(const char *k) {
    for (int i = 0; i < sN; i++) if (strcmp(sKey[i], k) == 0) return 1;
    return 0;
}

static int isNoise(const char *k) {
    if (!k) return 1;
    if (isSw(k)) return 1;
    if (strstr(k, "gamestoty")) return 1;
    if (strstr(k, "DisableControlSymbolAnimations")) return 1;
    if (strstr(k, "MTGCache")) return 1;
    return 0;
}

static void seedKeys(void) {
    @try {
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSDictionary *d = [ud dictionaryRepresentation];
        if (!d) return;
        for (NSString *k in d) {
            if (![k isKindOfClass:[NSString class]]) continue;
            const char *ks = [k UTF8String];
            if (!ks || strlen(ks) >= 39) continue;
            if (sN >= SK_MAX) break;
            strncpy(sKey[sN], ks, 39);
            sKey[sN][39] = 0;
            sN++;
        }
        mLog("[S] seed keys=%d\n", sN);
    } @catch (NSException *e) { mLog("[S] seed fail\n"); }
}

static void diffNow(int tag) {
    @try {
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSDictionary *d = [ud dictionaryRepresentation];
        if (!d) return;
        int added = 0;
        for (NSString *k in d) {
            if (![k isKindOfClass:[NSString class]]) continue;
            const char *ks = [k UTF8String];
            if (!ks || strlen(ks) >= 39) continue;
            if (isNoise(ks)) continue;
            if (sHas(ks)) continue;
            if (sN < SK_MAX) {
                strncpy(sKey[sN], ks, 39);
                sKey[sN][39] = 0;
                sN++;
            }
            if (added < 14) { mLog("[D%d+] %s\n", tag, ks); added++; }
        }
        mLog("[D%d] add=%d n=%d\n", tag, added, sN);
    } @catch (NSException *e) {}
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
        ZRect r = ZMakeRect(6, 58, 350, 320);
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
            int n = snprintf(gOut, sizeof(gOut), "v3.26 mir=%d sw=%d\n", gMir, mN);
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

static void diffTick(int tag, int left) {
    @autoreleasepool {
        diffNow(tag);
        if (left > 1) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ diffTick(tag + 1, left - 1); });
        }
    }
}

/* ---------------- boot ---------------- */
__attribute__((constructor)) static void zBoot(void) {
    @try {
        installHooks();
        mLog("[H] ok b=%d i=%d o=%d\n", oBool != 0, oInt != 0, oObj != 0);

        /* 3.5s：用户已进游戏，快照键名（只记名，不取值，不写盘） */
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            @autoreleasepool { seedKeys(); gMir = 1; mLog("[!] MIR ON\n"); }
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ beat(); });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(14.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ diffTick(1, 4); });
    } @catch (NSException *e) {}
}
