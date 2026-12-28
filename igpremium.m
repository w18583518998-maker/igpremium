#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <unistd.h>
#include <fcntl.h>
#include <string.h>
#include <stdio.h>
#include <stdarg.h>
#include <stdlib.h>

typedef struct { double x, y, w, h; } CDRect;

static int gFd = -1;
static char gBuf[8000];
static size_t gBufLen = 0;
static id gTV = nil;
static volatile int gDirty = 0;
static volatile int gInHook = 0;
static int gTicks = 0;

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

/* 键名只从 NSString 取，绝不走 description，避免递归 */
static const char *KS(id key) {
    if (!key) return NULL;
    if ([key isKindOfClass:[NSString class]]) return [(NSString *)key UTF8String];
    return NULL;
}

/* 值只对 NSString / NSNumber 做转换，其它一律给类名，零递归风险 */
static const char *VS(id v) {
    if (!v) return "(nil)";
    if ([v isKindOfClass:[NSString class]]) return [(NSString *)v UTF8String];
    if ([v isKindOfClass:[NSNumber class]]) return [(NSNumber *)v stringValue].UTF8String;
    return "(obj)";
}

static CDRect getBounds(id v) {
    CDRect r = { 0, 0, 375, 812 };
    if (!v) return r;
    return ((CDRect(*)(id, SEL))objc_msgSend)(v, S("bounds"));
}

static void L(const char *fmt, ...) {
    char tmp[900];
    va_list ap;
    size_t n, keep;

    va_start(ap, fmt);
    vsnprintf(tmp, sizeof(tmp), fmt, ap);
    va_end(ap);

    if (gFd >= 0) {
        write(gFd, tmp, strlen(tmp));
        write(gFd, "\n", 1);
    }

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

    W = getBounds([(NSArray *)wins objectAtIndex:0]).w;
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

static void refreshOverlay(void) {
    id s;
    size_t st;
    if (!gTV || !gDirty) return;
    gDirty = 0;
    st = gBufLen > 1600 ? gBufLen - 1600 : 0;
    s = ((id(*)(id, SEL, const char *))objc_msgSend)(CLS("NSString"),
        S("stringWithUTF8String:"), gBuf + st);
    if (s) void1(gTV, "setText:", s);
}

static void scanUD(void) {
    id d, dict, all, hit;
    NSUInteger i, cnt;

    d = call0(CLS("NSUserDefaults"), "standardUserDefaults");
    if (!d) return;

    dict = call0(d, "dictionaryRepresentation");
    if (!dict) return;

    /* 只按已知关键词直接取，不遍历全部键，避免频繁 objectForKey */
    hit = call0(d, "objectForKey:");
    (void)hit;

    all = call0(dict, "allKeys");
    if (!all) return;
    cnt = [(NSArray *)all count];
    if (cnt > 400) return;

    for (i = 0; i < cnt; i++) {
        const char *k = KS([(NSArray *)all objectAtIndex:i]);
        if (!k) continue;
        if (!isCL(k) && !ciHas(k, "cheat") && !ciHas(k, "vip")) continue;
        L("[UDSET] %s = %s", k, VS(call0(dict, "objectForKey:")));
    }
}

/* ---- NSUserDefaults hooks ---- */

static id (*o_ud_int)(id, SEL, id)  = NULL;
static id (*o_ud_obj)(id, SEL, id)  = NULL;
static BOOL (*o_ud_b)(id, SEL, id)  = NULL;

static id hook_ud_int(id self, SEL _cmd, id key) {
    id r;
    const char *k = KS(key);

    if (!isCL(k)) return o_ud_int ? o_ud_int(self, _cmd, key) : nil;
    if (gInHook) return o_ud_int ? o_ud_int(self, _cmd, key) : nil;

    gInHook = 1;
    r = o_ud_int ? o_ud_int(self, _cmd, key) : nil;
    L("[UDi] %s = %s -> 999999", k, VS(r));
    gInHook = 0;
    return [NSNumber numberWithInt:999999];
}

static BOOL hook_ud_b(id self, SEL _cmd, id key) {
    BOOL r;
    const char *k = KS(key);

    if (!isCL(k)) return o_ud_b ? o_ud_b(self, _cmd, key) : NO;
    if (gInHook) return o_ud_b ? o_ud_b(self, _cmd, key) : NO;

    gInHook = 1;
    r = o_ud_b ? o_ud_b(self, _cmd, key) : NO;
    L("[UDb] %s = %d -> YES", k, (int)r);
    gInHook = 0;
    return YES;
}

static id hook_ud_obj(id self, SEL _cmd, id key) {
    id r;
    const char *k = KS(key);

    if (!isCL(k)) return o_ud_obj ? o_ud_obj(self, _cmd, key) : nil;
    if (gInHook) return o_ud_obj ? o_ud_obj(self, _cmd, key) : nil;

    gInHook = 1;
    r = o_ud_obj ? o_ud_obj(self, _cmd, key) : nil;
    L("[UDo] %s = %s -> 999999", k, VS(r));
    gInHook = 0;
    return [NSNumber numberWithInt:999999];
}

/* ---- JSON hook：只扫顶层 key，不打印全文 ---- */

static id (*o_json)(id, SEL, id, unsigned long, id *) = NULL;

static id hook_json(id self, SEL _cmd, id data, unsigned long opt, id *err) {
    id r = o_json ? o_json(self, _cmd, data, opt, err) : nil;

    if (!r || gInHook) return r;
    if (![r isKindOfClass:[NSDictionary class]]) return r;

    gInHook = 1;
    @try {
        NSDictionary *d = (NSDictionary *)r;
        NSArray *keys = [d allKeys];
        NSUInteger i, cnt = [keys count];
        int shown = 0;
        if (cnt < 400) {
            for (i = 0; i < cnt && shown < 8; i++) {
                const char *k = KS([keys objectAtIndex:i]);
                if (!k) continue;
                if (!ciHas(k, "cheat") && !ciHas(k, "vip") && !ciHas(k, "limit") &&
                    !ciHas(k, "entitle") && !ciHas(k, "premium")) continue;
                L("[JSON] %s = %s", k, VS([d objectForKey:[keys objectAtIndex:i]]));
                shown++;
            }
        }
    } @catch (id e) {
    }
    gInHook = 0;
    return r;
}

static void hookIns(Class c, const char *sn, IMP imp, IMP *old) {
    Method m;
    if (!c || !sn) return;
    m = class_getInstanceMethod(c, S(sn));
    if (m) *old = method_setImplementation(m, imp);
}

static void hookCls(Class c, const char *sn, IMP imp, IMP *old) {
    Method m;
    if (!c || !sn) return;
    m = class_getClassMethod(c, S(sn));
    if (m) *old = method_setImplementation(m, imp);
}

static void installAll(void) {
    Class ud = objc_getClass("NSUserDefaults");
    Class js = objc_getClass("NSJSONSerialization");

    buildOverlay();
    L("=== igpremium v3.13 ===");

    if (ud) {
        hookIns(ud, "integerForKey:", (IMP)hook_ud_int, (IMP *)&o_ud_int);
        hookIns(ud, "boolForKey:",    (IMP)hook_ud_b,   (IMP *)&o_ud_b);
        hookIns(ud, "objectForKey:",  (IMP)hook_ud_obj, (IMP *)&o_ud_obj);
        L("[hook] UserDefaults ok");
    } else {
        L("[hook] UserDefaults MISS");
    }

    if (js) {
        hookCls(js, "JSONObjectWithData:options:error:", (IMP)hook_json, (IMP *)&o_json);
        L("[hook] JSON ok");
    } else {
        L("[hook] JSON MISS");
    }

    scanUD();
    L("[ready] point 4th cheat");
}

static void loopTick(void) {
    gTicks++;
    buildOverlay();
    if (gTicks % 2 == 0) scanUD();
    gDirty = 1;
    refreshOverlay();
    if (gTicks < 40) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            loopTick();
        });
    }
}

__attribute__((constructor))
static void init_all(void) {
    const char *home = getenv("HOME");
    if (home) {
        char path[512];
        snprintf(path, sizeof(path), "%s/Documents/igpremium_dump.txt", home);
        gFd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        installAll();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            loopTick();
        });
    });
}
