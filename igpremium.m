#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>
#include <stdio.h>
#include <stdarg.h>

typedef struct { double x, y, w, h; } CDRect;

static char gBuf[6000];
static size_t gBufLen = 0;
static id gTV = nil;
static volatile int gDirty = 1;

static SEL S(const char *n) { return sel_registerName(n); }
static id  CLS(const char *n) { return (id)objc_getClass(n); }

static id call0(id o, const char *s) {
    if (!o) return nil;
    return ((id(*)(id, SEL))objc_msgSend)(o, S(s));
}
static void void1(id o, const char *s, id a) {
    if (!o) return;
    ((void(*)(id, SEL, id))objc_msgSend)(o, S(s), a);
}

static int ciHas(const char *h, const char *n) {
    size_t hl, nl, i;
    if (!h || !n) return 0;
    hl = strlen(h); nl = strlen(n);
    if (nl == 0 || hl < nl) return 0;
    for (i = 0; i + nl <= hl; i++) {
        if (strncasecmp(h + i, n, nl) == 0) return 1;
    }
    return 0;
}

static int isCL(const char *s) { return s && ciHas(s, "cheatlimit"); }

static const char *KS(id key) {
    if (!key) return NULL;
    if (![key isKindOfClass:[NSString class]]) return NULL;
    return [(NSString *)key UTF8String];
}

static const char *VS(id v) {
    if (!v) return "(nil)";
    if ([v isKindOfClass:[NSNumber class]])
        return [[(NSNumber *)v stringValue] UTF8String];
    if ([v isKindOfClass:[NSString class]])
        return [(NSString *)v UTF8String];
    return "(obj)";
}

static void L(const char *fmt, ...) {
    char tmp[600];
    va_list ap;
    size_t n, keep;

    va_start(ap, fmt);
    vsnprintf(tmp, sizeof(tmp), fmt, ap);
    va_end(ap);

    n = strlen(tmp);
    if (gBufLen + n + 2 >= sizeof(gBuf)) {
        keep = 2500;
        if (gBufLen > keep) {
            memmove(gBuf, gBuf + (gBufLen - keep), keep);
            gBufLen = keep;
        } else {
            gBufLen = 0;
        }
    }
    memcpy(gBuf + gBufLen, tmp, n);
    gBufLen += n;
    gBuf[gBufLen++] = '\n';
    gBuf[gBufLen] = 0;
    gDirty = 1;
}

static void buildOverlay(void) {
    id app, wins, tv, font, white, black;
    CDRect f;
    double W;

    if (gTV) return;
    app = call0(CLS("UIApplication"), "sharedApplication");
    if (!app) return;
    wins = call0(app, "windows");
    if (!wins) return;
    if ([(NSArray *)wins count] == 0) return;

    W = ((CDRect(*)(id, SEL))objc_msgSend)([(NSArray *)wins objectAtIndex:0], S("bounds")).w;
    if (W < 100) W = 375;

    tv = call0(CLS("UITextView"), "alloc");
    if (!tv) return;
    tv = call0(tv, "init");
    if (!tv) return;

    f.x = 6; f.y = 50; f.w = W - 12; f.h = 170;
    ((void(*)(id, SEL, CDRect))objc_msgSend)(tv, S("setFrame:"), f);

    font = ((id(*)(id, SEL, double))objc_msgSend)(CLS("UIFont"), S("systemFontOfSize:"), 10.0);
    if (font) void1(tv, "setFont:", font);

    white = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
        CLS("UIColor"), S("colorWithRed:green:blue:alpha:"), 1.0, 1.0, 1.0, 1.0);
    black = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
        CLS("UIColor"), S("colorWithRed:green:blue:alpha:"), 0.0, 0.0, 0.0, 1.0);
    if (white) void1(tv, "setBackgroundColor:", white);
    if (black) void1(tv, "setTextColor:", black);

    ((void(*)(id, SEL, int))objc_msgSend)(tv, S("setEditable:"), 0);
    ((void(*)(id, SEL, int))objc_msgSend)(tv, S("setSelectable:"), 0);
    ((void(*)(id, SEL, int))objc_msgSend)(tv, S("setScrollEnabled:"), 0);
    ((void(*)(id, SEL, int))objc_msgSend)(tv, S("setUserInteractionEnabled:"), 0);
    ((void(*)(id, SEL, double))objc_msgSend)(tv, S("setAlpha:"), 0.72);

    void1([(NSArray *)wins objectAtIndex:0], "addSubview:", tv);
    gTV = tv;
}

static void showText(void) {
    id s;
    if (!gTV) return;
    gDirty = 0;
    s = ((id(*)(id, SEL, const char *))objc_msgSend)(CLS("NSString"),
        S("stringWithUTF8String:"), gBuf);
    if (s) void1(gTV, "setText:", s);
}

static void heartbeat(void) {
    buildOverlay();
    if (gDirty) showText();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        heartbeat();
    });
}

/* ---- NSUserDefaults 三个读方法 ---- */

static id (*o_ud_obj)(id, SEL, id) = NULL;
static NSInteger (*o_ud_int)(id, SEL, id) = NULL;
static BOOL (*o_ud_b)(id, SEL, id) = NULL;

static id hook_ud_obj(id self, SEL _cmd, id key) {
    id r = o_ud_obj ? o_ud_obj(self, _cmd, key) : nil;
    const char *k = KS(key);
    if (!k) return r;
    if (isCL(k)) {
        L("[UDo] %s = %s -> 999999", k, VS(r));
        return [NSNumber numberWithInt:999999];
    }
    if (ciHas(k, "cheat")) L("[key] %s = %s", k, VS(r));
    return r;
}

static NSInteger hook_ud_int(id self, SEL _cmd, id key) {
    NSInteger r = o_ud_int ? o_ud_int(self, _cmd, key) : 0;
    const char *k = KS(key);
    if (!k) return r;
    if (isCL(k)) {
        L("[UDi] %s = %ld -> 999999", k, (long)r);
        return 999999;
    }
    return r;
}

static BOOL hook_ud_b(id self, SEL _cmd, id key) {
    BOOL r = o_ud_b ? o_ud_b(self, _cmd, key) : NO;
    const char *k = KS(key);
    if (!k) return r;
    if (isCL(k)) {
        L("[UDb] %s = %d -> YES", k, (int)r);
        return YES;
    }
    return r;
}

static void hookIns(Class c, const char *sn, IMP imp, IMP *old) {
    Method m;
    if (!c || !sn) return;
    m = class_getInstanceMethod(c, S(sn));
    if (m) {
        *old = method_setImplementation(m, imp);
        L("[hook] %s ok", sn);
    } else {
        L("[hook] %s MISS", sn);
    }
}

static void installAll(void) {
    Class ud;

    buildOverlay();
    L("=== igpremium v3.14 ===");

    ud = objc_getClass("NSUserDefaults");
    if (ud) {
        hookIns(ud, "objectForKey:",  (IMP)hook_ud_obj, (IMP *)&o_ud_obj);
        hookIns(ud, "integerForKey:", (IMP)hook_ud_int, (IMP *)&o_ud_int);
        hookIns(ud, "boolForKey:",    (IMP)hook_ud_b,   (IMP *)&o_ud_b);
    } else {
        L("[hook] NSUserDefaults MISS");
    }

    L("[ready] now tap 4th cheat");
    showText();
}

__attribute__((constructor))
static void init_all(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        installAll();
        heartbeat();
    });
}
