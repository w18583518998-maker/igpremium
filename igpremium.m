// igpremium.m -- v3.25  MIRROR + KEYDIFF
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

#define MLB 2600
#define NLB 1000
static char gMBuf[MLB];
static int  gMLen;
static char gNBuf[NLB];
static int  gNLen;
static char gOut[3500];

static volatile int gMir;
static volatile int gVerb;
static volatile int gMLogN;

static id gUD;
static id gLab;

static void roll(char *b, int *len, int cap) {
    if (*len > cap - 400) {
        int cut = cap / 2;
        memmove(b, b + cut, (size_t)(*len - cut));
        *len -= cut;
    }
}

static void mLog(const char *fmt, ...) {
    roll(gMBuf, &gMLen, MLB);
    va_list ap; va_start(ap, fmt);
    int n = vsnprintf(gMBuf + gMLen, (size_t)(MLB - gMLen - 1), fmt, ap);
    va_end(ap);
    if (n > 0) gMLen += n;
}

static void nLog(const char *fmt, ...) {
    if (!gVerb) return;
    roll(gNBuf, &gNLen, NLB);
    va_list ap; va_start(ap, fmt);
    int n = vsnprintf(gNBuf + gNLen, (size_t)(NLB - gNLen - 1), fmt, ap);
    va_end(ap);
    if (n > 0) gNLen += n;
}

/* ---------------- mirror ---------------- */
#define MK_MAX 120
static char mKey[MK_MAX][52];
static int  mVal[MK_MAX];
static int  mN;

static int mFind(const char *k) {
    if (!k) return -1;
    for (int i = 0; i < mN; i++) if (strcmp(mKey[i], k) == 0) return i;
    return -1;
}

static void mSet(const char *k, int v) {
    if (!k) return;
    int i = mFind(k);
    if (i >= 0) { mVal[i] = v; return; }
    if (mN >= MK_MAX) { mLog("[M] table full %s\n", k); return; }
    strncpy(mKey[mN], k, 51);
    mKey[mN][51] = 0;
    mVal[mN] = v;
    mN++;
}

static int isSw(const char *k) {
    if (!k) return 0;
    return (strstr(k, "switch") != NULL || strstr(k, "Switch") != NULL);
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
    if (!gUD) gUD = self;
    if (!oBool) return NO;
    if (gMir && key && [key isKindOfClass:[NSString class]]) {
        const char *k = [key UTF8String];
        if (k && isSw(k)) {
            int i = mFind(k);
            if (i >= 0) {
                if (gMLogN < 30) { mLog("[M] R %s = %d\n", k, mVal[i]); gMLogN++; }
                return mVal[i] ? YES : NO;
            }
        }
    }
    BOOL r = oBool(self, _cmd, key);
    return r;
}

static NSInteger zInt(id self, SEL _cmd, id key) {
    if (!gUD) gUD = self;
    if (!oInt) return 0;
    if (gMir && key && [key isKindOfClass:[NSString class]]) {
        const char *k = [key UTF8String];
        if (k && isSw(k)) {
            int i = mFind(k);
            if (i >= 0) {
                if (gMLogN < 30) { mLog("[M] Ri %s = %d\n", k, mVal[i]); gMLogN++; }
                return mVal[i];
            }
        }
    }
    return oInt(self, _cmd, key);
}

static id zObj(id self, SEL _cmd, id key) {
    if (!gUD) gUD = self;
    if (!oObj) return nil;
    if (gMir && key && [key isKindOfClass:[NSString class]]) {
        const char *k = [key UTF8String];
        if (k && isSw(k)) {
            int i = mFind(k);
            if (i >= 0) {
                if (gMLogN < 30) { mLog("[M] Ro %s = %d\n", k, mVal[i]); gMLogN++; }
                return [NSNumber numberWithBool:(mVal[i] ? YES : NO)];
            }
        }
    }
    return oObj(self, _cmd, key);
}

static void zSetB(id self, SEL _cmd, BOOL v, id key) {
    if (!gUD) gUD = self;
    if (!oSetB) return;
    if (key && [key isKindOfClass:[NSString class]]) {
        const char *k = [key UTF8String];
        if (k && isSw(k)) {
            mSet(k, v ? 1 : 0);
            oSetB(self, _cmd, NO, key);          /* 磁盘永远留 0，计数硬不起来 */
            if (gMir) mLog("[Wm] %s -> mir %d / disk 0\n", k, v ? 1 : 0);
            return;
        }
        if (gVerb) nLog("[Wb] %s = %d\n", k, v ? 1 : 0);
    }
    oSetB(self, _cmd, v, key);
}

static void zSetI(id self, SEL _cmd, NSInteger v, id key) {
    if (!gUD) gUD = self;
    if (!oSetI) return;
    if (key && [key isKindOfClass:[NSString class]]) {
        const char *k = [key UTF8String];
        if (k && isSw(k)) {
            mSet(k, (int)v);
            oSetI(self, _cmd, 0, key);
            if (gMir) mLog("[Wm] %s -> mir %ld / disk 0\n", k, (long)v);
            return;
        }
        if (gVerb) nLog("[Wi] %s = %ld\n", k, (long)v);
    }
    oSetI(self, _cmd, v, key);
}

static void zSetO(id self, SEL _cmd, id v, id key) {
    if (!gUD) gUD = self;
    if (!oSetO) return;
    if (key && [key isKindOfClass:[NSString class]]) {
        const char *k = [key UTF8String];
        if (k && isSw(k)) {
            int b = 0;
            if (v && [v isKindOfClass:[NSNumber class]]) b = [v boolValue] ? 1 : 0;
            mSet(k, b);
            oSetO(self, _cmd, [NSNumber numberWithBool:NO], key);
            if (gMir) mLog("[Wm] %s -> mir %d / disk 0\n", k, b);
            return;
        }
        if (gVerb) {
            const char *ds = "";
            if (v && [v respondsToSelector:@selector(description)]) {
                const char *t = [[v description] UTF8String];
                if (t) ds = t;
            }
            nLog("[Wo] %s = %s\n", k, ds);
        }
    }
    oSetO(self, _cmd, v, key);
}

static void zRem(id self, SEL _cmd, id key) {
    if (!gUD) gUD = self;
    if (oRem) oRem(self, _cmd, key);
    if (key && [key isKindOfClass:[NSString class]]) {
        const char *k = [key UTF8String];
        if (k && isSw(k)) {
            int i = mFind(k);
            if (i >= 0) mVal[i] = 0;
            mLog("[Wm] %s removed -> mir 0\n", k);
        }
    }
}

static void installHooks(void) {
    Class c = objc_getClass("NSUserDefaults");
    if (!c) { mLog("[H] NO NSUserDefaults\n"); return; }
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
    mLog("[H] hooks ok b=%d i=%d o=%d\n", oBool != 0, oInt != 0, oObj != 0);
}

/* ---------------- key diff ---------------- */
typedef struct { char k[44]; char v[44]; } KV;
static KV  sBase[420];
static int sBaseN;
static int sBaseOK;

static int isNoise(const char *k) {
    if (!k) return 1;
    if (strstr(k, "switch")) return 1;
    if (strstr(k, "Switch")) return 1;
    if (strstr(k, "gamestoty")) return 1;
    if (strstr(k, "DisableControlSymbolAnimations")) return 1;
    if (strstr(k, "MTGCacheLastDownloadSuccessTime")) return 1;
    return 0;
}

static void snapBase(void) {
    if (sBaseOK) return;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if (!ud) return;
    NSDictionary *d = [ud dictionaryRepresentation];
    if (!d) return;
    sBaseN = 0;
    for (NSString *k in d) {
        if (sBaseN >= 420) break;
        if (![k isKindOfClass:[NSString class]]) continue;
        const char *ks = [k UTF8String];
        if (!ks || strlen(ks) >= 44) continue;
        id v = [d objectForKey:k];
        const char *vs = "(nil)";
        if (v) {
            NSString *ds = [v description];
            if (ds) { const char *t = [ds UTF8String]; if (t) vs = t; }
        }
        strncpy(sBase[sBaseN].k, ks, 43);
        sBase[sBaseN].k[43] = 0;
        strncpy(sBase[sBaseN].v, vs, 43);
        sBase[sBaseN].v[43] = 0;
        sBaseN++;
    }
    sBaseOK = 1;
    mLog("[S] base keys=%d\n", sBaseN);
}

static void diffNow(int tag) {
    if (!sBaseOK) return;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if (!ud) return;
    NSDictionary *d = [ud dictionaryRepresentation];
    if (!d) return;
    int shown = 0;
    int total = 0;
    for (NSString *k in d) {
        total++;
        if (shown > 40) break;
        if (![k isKindOfClass:[NSString class]]) continue;
        const char *ks = [k UTF8String];
        if (!ks || strlen(ks) >= 44) continue;
        if (isNoise(ks)) continue;
        id v = [d objectForKey:k];
        const char *vs = "(nil)";
        if (v) {
            NSString *ds = [v description];
            if (ds) { const char *t = [ds UTF8String]; if (t) vs = t; }
        }
        int bi = -1;
        for (int i = 0; i < sBaseN; i++) {
            if (strcmp(sBase[i].k, ks) == 0) { bi = i; break; }
        }
        if (bi < 0) {
            mLog("[D%d +] %s = %s\n", tag, ks, vs);
            shown++;
        } else if (strcmp(sBase[bi].v, vs) != 0) {
            mLog("[D%d ~] %s : %s -> %s\n", tag, ks, sBase[bi].v, vs);
            shown++;
        }
    }
    mLog("[D%d] total=%d shown=%d\n", tag, total, shown);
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
    mLog("[O] overlay attached\n");
}

static void buildOut(void) {
    int n = 0;
    n = snprintf(gOut, sizeof(gOut), "v3.25 MIR+DIFF  mir=%d verb=%d\n", gMir, gVerb);
    if (gMLen > 0 && n < (int)sizeof(gOut) - 32) {
        int room = (int)sizeof(gOut) - n - 2;
        int take = gMLen < room ? gMLen : room;
        memcpy(gOut + n, gMBuf, (size_t)take);
        n += take;
    }
    if (gNLen > 0 && n < (int)sizeof(gOut) - 340) {
        n += snprintf(gOut + n, sizeof(gOut) - n, "\n-- noise --\n");
        int room = (int)sizeof(gOut) - n - 2;
        int take = gNLen < room ? gNLen : room;
        memcpy(gOut + n, gNBuf, (size_t)take);
        n += take;
    }
    gOut[n] = 0;
}

static void beat(void) {
    @autoreleasepool {
        buildOut();
        if (!gLab) attachOverlay();
        if (gLab) {
            NSString *s = [NSString stringWithUTF8String:gOut];
            if (s) ((void(*)(id, SEL, id))objc_msgSend)(gLab, sel_registerName("setText:"), s);
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ beat(); });
    }
}

static void diffTick(int tag, int left) {
    @autoreleasepool {
        diffNow(tag);
        if (left > 1) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ diffTick(tag + 1, left - 1); });
        }
    }
}

/* ---------------- boot ---------------- */
__attribute__((constructor)) static void zBoot(void) {
    mLog("v3.25 boot\n");
    installHooks();

    /* 0.6s：把上一版残留的 -switch 全清 0（此时 gMir=0，直接落盘 0） */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        @autoreleasepool {
            NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
            NSDictionary *d = [ud dictionaryRepresentation];
            int cnt = 0;
            for (NSString *k in d) {
                if (![k isKindOfClass:[NSString class]]) continue;
                if (![k hasSuffix:@"-switch"]) continue;
                [ud setBool:NO forKey:k];
                cnt++;
            }
            mLog("[C] disk switch cleared=%d\n", cnt);

            /* 基线快照：此刻用户还没进菜单 */
            snapBase();

            gMir = 1;
            mLog("[!] MIR ON\n");
        }
    });

    /* 1.2s：起浮层 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ beat(); });

    /* 4s：开噪声日志 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ gVerb = 1; mLog("[!] VERB ON\n"); });

    /* 12s 起每 6s diff 一次，共 5 次 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ diffTick(1, 5); });
}
