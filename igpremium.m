// igpremium.m -- v3.29  MIRROR + MENU CLASS PROBE + KEYWORD SWIZZLE
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <strings.h>

typedef struct { double x, y, w, h; } ZRect;
static ZRect ZMakeRect(double x, double y, double w, double h) {
    ZRect r; r.x = x; r.y = y; r.w = w; r.h = h; return r;
}

#define MLB 3200
static char gMBuf[MLB];
static int  gMLen;
static char gOut[3600];

static volatile int gMir;
static id gLab;
static __thread int tBusy;

static void mLog(const char *fmt, ...) {
    if (gMLen > MLB - 500) {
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

static int isSw(const char *k) { return k ? ciHas(k, "switch") : 0; }

/* ---------------- mirror ---------------- */
#define MK_MAX 160
static char mKey[MK_MAX][48];
static signed char mVal[MK_MAX];
static int  mN;

static int mFind(const char *k) {
    for (int i = 0; i < mN; i++) if (strcmp(mKey[i], k) == 0) return i;
    return -1;
}

static void mSet(const char *k, int v) {
    int i = mFind(k);
    if (i >= 0) { mVal[i] = (signed char)(v ? 1 : 0); return; }
    if (mN >= MK_MAX) return;
    strncpy(mKey[mN], k, 47);
    mKey[mN][47] = 0;
    mVal[mN] = (signed char)(v ? 1 : 0);
    mN++;
}

/* ---------------- defaults hooks（只保留镜像，去掉了全部 limit/vip 猜测） ---------------- */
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
                if (i < 0 || mVal[i] < 0) { mSet(k, oBool(self, _cmd, key) ? 1 : 0); i = mFind(k); }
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
                if (i < 0 || mVal[i] < 0) { mSet(k, (int)oInt(self, _cmd, key)); i = mFind(k); }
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
            if (k && isSw(k)) { mSet(k, v ? 1 : 0); tBusy = 1; oSetB(self, _cmd, NO, key); tBusy = 0; return; }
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
            if (k && isSw(k)) { mSet(k, (int)v); tBusy = 1; oSetI(self, _cmd, 0, key); tBusy = 0; return; }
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
                tBusy = 1; oSetO(self, _cmd, z, key); tBusy = 0;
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

/* ---------------- 关键字 swizzle ---------------- */
static BOOL zYes(id self, SEL _cmd) { return YES; }

static int kwWant(const char *n) {
    if (!n) return 0;
    if (ciHas(n, "vip"))        return 1;
    if (ciHas(n, "premium"))    return 1;
    if (ciHas(n, "ispro"))      return 1;
    if (ciHas(n, "hasaccess"))  return 1;
    if (ciHas(n, "limitreach")) return 1;
    if (ciHas(n, "canenable"))  return 1;
    if (ciHas(n, "isunlock"))   return 1;
    if (ciHas(n, "issubscrib")) return 1;
    if (ciHas(n, "ispurchas"))  return 1;
    if (ciHas(n, "allowed"))    return 1;
    if (ciHas(n, "isenabled"))  return 1;
    return 0;
}

#define PROBED_MAX 6
static const void *gProbed[PROBED_MAX];
static int gProbedN;

static int alreadyProbed(Class c) {
    for (int i = 0; i < gProbedN; i++) if ((const void *)c == gProbed[i]) return 1;
    return 0;
}

static void probeClass(Class c) {
    if (!c || alreadyProbed(c)) return;
    if (gProbedN < PROBED_MAX) gProbed[gProbedN++] = (const void *)c;

    const char *cn = class_getName(c);
    mLog("=== CLASS %s\n", cn);

    unsigned int n = 0;
    Method *ms = class_copyMethodList(c, &n);
    if (ms) {
        mLog("[m] count=%u\n", n);
        unsigned int cap = n < 55 ? n : 55;
        int hit = 0;
        for (unsigned int i = 0; i < cap; i++) {
            const char *sn = sel_getName(method_getName(ms[i]));
            if (!sn) continue;
            char cut[46];
            strncpy(cut, sn, 45); cut[45] = 0;
            mLog("  .%s\n", cut);

            if (kwWant(sn)) {
                const char *enc = method_getTypeEncoding(ms[i]);
                unsigned na = method_getNumberOfArguments(ms[i]);
                if (enc && na == 2 && (enc[0] == 'B' || enc[0] == 'c')) {
                    method_setImplementation(ms[i], (IMP)zYes);
                    mLog("  >> FORCE YES %s\n", cut);
                    hit++;
                }
            }
        }
        mLog("[m] forced=%d\n", hit);
        free(ms);
    }

    unsigned int ivn = 0;
    Ivar *ivs = class_copyIvarList(c, &ivn);
    if (ivs) {
        mLog("[i] count=%u\n", ivn);
        unsigned int cap = ivn < 26 ? ivn : 26;
        for (unsigned int i = 0; i < cap; i++) {
            const char *in = ivar_getName(ivs[i]);
            const char *it = ivar_getTypeEncoding(ivs[i]);
            if (in && it) {
                char a[40], b[26];
                strncpy(a, in, 39); a[39] = 0;
                strncpy(b, it, 25); b[25] = 0;
                mLog("  i.%s : %s\n", a, b);
            }
        }
        free(ivs);
    }
    mLog("=== END %s\n", cn);
}

/* ---------------- 视图文字采集 + 付费页识别 ---------------- */
static id cls(const char *n) { return (id)objc_getClass(n); }

static BOOL isKind(id o, const char *cn) {
    Class c = objc_getClass(cn);
    if (!o || !c) return NO;
    return ((BOOL(*)(id, SEL, Class))objc_msgSend)(o, sel_registerName("isKindOfClass:"), c);
}

static void collectText(id v, char *out, int cap, int depth) {
    if (!v || depth > 14) return;
    int len = (int)strlen(out);
    if (len > cap - 120) return;
    @try {
        if (isKind(v, "UILabel")) {
            id t = ((id(*)(id, SEL))objc_msgSend)(v, sel_registerName("text"));
            if (t && isKind(t, "NSString")) {
                const char *ts = [t UTF8String];
                if (ts) {
                    int n = (int)strlen(ts);
                    if (len + n + 2 < cap) { memcpy(out + len, ts, (size_t)n); out[len + n] = '|'; out[len + n + 1] = 0; }
                }
            }
        } else if (isKind(v, "UIButton")) {
            id t = ((id(*)(id, SEL, unsigned long))objc_msgSend)(v, sel_registerName("titleForState:"), (unsigned long)0);
            if (t && isKind(t, "NSString")) {
                const char *ts = [t UTF8String];
                if (ts) {
                    int n = (int)strlen(ts);
                    if (len + n + 2 < cap) { memcpy(out + len, ts, (size_t)n); out[len + n] = '|'; out[len + n + 1] = 0; }
                }
            }
        }
        id subs = ((id(*)(id, SEL))objc_msgSend)(v, sel_registerName("subviews"));
        if (!subs) return;
        NSUInteger n = ((NSUInteger(*)(id, SEL))objc_msgSend)(subs, sel_registerName("count"));
        if (n > 60) n = 60;
        for (NSUInteger i = 0; i < n; i++) {
            id s = ((id(*)(id, SEL, NSUInteger))objc_msgSend)(subs, sel_registerName("objectAtIndex:"), i);
            collectText(s, out, cap, depth + 1);
        }
    } @catch (NSException *e) {}
}

static void inspectVC(id vc) {
    @autoreleasepool {
        if (!vc) return;
        Class c = object_getClass(vc);
        const char *cn = c ? class_getName(c) : "nil";

        probeClass(c);

        char *buf = (char *)malloc(2000);
        if (!buf) return;
        buf[0] = 0;
        @try {
            id view = ((id(*)(id, SEL))objc_msgSend)(vc, sel_registerName("view"));
            collectText(view, buf, 2000, 0);
        } @catch (NSException *e) {}

        char head[70];
        strncpy(head, buf, 69); head[69] = 0;
        mLog("[V] %s :: %s\n", cn, head);

        int pay = 0;
        if (ciHas(buf, "cheat limit"))        pay = 1;
        if (ciHas(buf, "cheats at a time"))   pay = 1;
        if (ciHas(buf, "unlimited mod menu")) pay = 1;
        if (ciHas(buf, "maybe later"))        pay = 1;

        if (pay) {
            mLog("[K] PAYWALL TEXT HIT\n");
            @try {
                ((void(*)(id, SEL, BOOL, id))objc_msgSend)(vc, sel_registerName("dismissViewControllerAnimated:completion:"), NO, nil);
                mLog("[K] dismissed\n");
            } @catch (NSException *e) { mLog("[K] dismiss fail\n"); }
        }
        free(buf);
    }
}

/* ---------------- present hook ---------------- */
static void (*oPres)(id, SEL, id, BOOL, id);

static int isSys(const char *cn) {
    if (!cn) return 1;
    if (strncmp(cn, "SF", 2) == 0) return 1;
    if (strncmp(cn, "_UI", 3) == 0) return 1;
    if (strncmp(cn, "UI", 2) == 0) return 1;
    return 0;
}

static void zPres(id self, SEL _cmd, id vc, BOOL anim, id comp) {
    if (oPres) oPres(self, _cmd, vc, anim, comp);
    if (!vc) return;
    const char *cn = object_getClassName(vc);
    if (isSys(cn)) return;
    @try { mLog("[P] %.60s\n", cn); } @catch (NSException *e) {}
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ inspectVC(vc); });
}

static void installVCHooks(void) {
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
        ZRect r = ZMakeRect(6, 50, 362, 400);
        lab = ((FInitFrame)objc_msgSend)(lab, sel_registerName("initWithFrame:"), r);
        if (!lab) return;
        id col = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
            cls("UIColor"), sel_registerName("colorWithRed:green:blue:alpha:"), 0.0, 0.0, 0.0, 0.66);
        ((void(*)(id, SEL, id))objc_msgSend)(lab, sel_registerName("setBackgroundColor:"), col);
        id wht = ((id(*)(id, SEL))objc_msgSend)(cls("UIColor"), sel_registerName("whiteColor"));
        ((void(*)(id, SEL, id))objc_msgSend)(lab, sel_registerName("setTextColor:"), wht);
        id fnt = ((id(*)(id, SEL, double))objc_msgSend)(cls("UIFont"), sel_registerName("systemFontOfSize:"), 7.4);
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
            int n = snprintf(gOut, sizeof(gOut), "v3.29 mir=%d sw=%d probed=%d\n", gMir, mN, gProbedN);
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
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ beat(); });
    }
}

__attribute__((constructor)) static void zBoot(void) {
    @try {
        installDefaultsHooks();
        installVCHooks();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ beat(); });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            @autoreleasepool { gMir = 1; mLog("[!] MIR ON\n"); }
        });
    } @catch (NSException *e) {}
}
