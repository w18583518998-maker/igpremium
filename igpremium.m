#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <string.h>
#include <stdio.h>
#include <stdarg.h>

typedef struct { double x, y, w, h; } CDRect;

static char gBuf[6000];
static size_t gLen = 0;
static id gTV = nil;
static volatile int gDirty = 1;
static volatile int gIn = 0;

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

static int isVipWord(const char *s) {
    if (!s) return 0;
    if (ciHas(s, "vip")) return 1;
    if (ciHas(s, "tier")) return 1;
    if (ciHas(s, "member")) return 1;
    if (ciHas(s, "premium")) return 1;
    if (ciHas(s, "entitle")) return 1;
    if (ciHas(s, "subscri")) return 1;
    if (ciHas(s, "grant")) return 1;
    if (isCL(s)) return 1;
    return 0;
}

static int noise(const char *k) {
    if (!k) return 1;
    if (ciHas(k, "uniquePageGroup")) return 1;
    if (ciHas(k, "AdTracking")) return 1;
    if (ciHas(k, "limit_trk")) return 1;
    if (ciHas(k, "cache_size")) return 1;
    if (ciHas(k, "AppleLanguages")) return 1;
    if (ciHas(k, "AppleLocale")) return 1;
    if (ciHas(k, "NSGlobalDomain")) return 1;
    if (ciHas(k, "WebKit")) return 1;
    if (ciHas(k, "GPP")) return 1;
    if (ciHas(k, "TCF")) return 1;
    if (ciHas(k, "Consent")) return 1;
    return 0;
}

static const char *KS(id key) {
    if (!key) return NULL;
    if (![key isKindOfClass:[NSString class]]) return NULL;
    return [(NSString *)key UTF8String];
}

static const char *VS(id v) {
    if (!v) return "(nil)";
    if ([v isKindOfClass:[NSNumber class]])
        return [[(NSNumber *)v stringValue] UTF8String];
    if ([v isKindOfClass:[NSString class]]) {
        const char *s = [(NSString *)v UTF8String];
        if (s && strlen(s) > 50) {
            static char tb[64];
            strncpy(tb, s, 50);
            tb[50] = 0;
            return tb;
        }
        return s;
    }
    if ([v isKindOfClass:[NSArray class]])
        return [[NSString stringWithFormat:@"array(%lu)",
            (unsigned long)[(NSArray *)v count]] UTF8String];
    if ([v isKindOfClass:[NSDictionary class]])
        return [[NSString stringWithFormat:@"dict(%lu)",
            (unsigned long)[(NSDictionary *)v count]] UTF8String];
    return "(obj)";
}

static void L(const char *fmt, ...) {
    char tmp[420];
    va_list ap;
    size_t n, keep;

    va_start(ap, fmt);
    vsnprintf(tmp, sizeof(tmp), fmt, ap);
    va_end(ap);

    n = strlen(tmp);
    if (gLen + n + 2 >= sizeof(gBuf)) {
        keep = 2600;
        if (gLen > keep) {
            memmove(gBuf, gBuf + (gLen - keep), keep);
            gLen = keep;
        } else {
            gLen = 0;
        }
    }
    memcpy(gBuf + gLen, tmp, n);
    gLen += n;
    gBuf[gLen++] = '\n';
    gBuf[gLen] = 0;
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

    f.x = 6; f.y = 50; f.w = W - 12; f.h = 230;
    ((void(*)(id, SEL, CDRect))objc_msgSend)(tv, S("setFrame:"), f);

    font = ((id(*)(id, SEL, double))objc_msgSend)(CLS("UIFont"), S("systemFontOfSize:"), 9.5);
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
    ((void(*)(id, SEL, double))objc_msgSend)(tv, S("setAlpha:"), 0.75);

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

/* ---- UserDefaults 只读观察 ---- */

static id (*o_obj)(id, SEL, id) = NULL;
static NSInteger (*o_int)(id, SEL, id) = NULL;
static BOOL (*o_bool)(id, SEL, id) = NULL;

static void note(const char *tag, const char *k, const char *v) {
    if (!k || gIn) return;
    if (strlen(k) > 45) return;
    if (noise(k)) return;
    if (!isVipWord(k) && !ciHas(k, "cheat")) return;
    gIn = 1;
    L("%s %s = %s", tag, k, v ? v : "(?)");
    gIn = 0;
}

static id h_obj(id self, SEL _cmd, id key) {
    id r = o_obj ? o_obj(self, _cmd, key) : nil;
    note("[R]", KS(key), VS(r));
    return r;
}

static NSInteger h_int(id self, SEL _cmd, id key) {
    NSInteger r = o_int ? o_int(self, _cmd, key) : 0;
    const char *k = KS(key);
    if (k && !gIn && !noise(k) && (isVipWord(k) || ciHas(k, "cheat")) && strlen(k) < 45) {
        gIn = 1;
        L("[Ri] %s = %ld", k, (long)r);
        gIn = 0;
    }
    return r;
}

static BOOL h_bool(id self, SEL _cmd, id key) {
    BOOL r = o_bool ? o_bool(self, _cmd, key) : NO;
    const char *k = KS(key);
    if (k && !gIn && !noise(k) && (isVipWord(k) || ciHas(k, "cheat")) && strlen(k) < 45) {
        gIn = 1;
        L("[Rb] %s = %d", k, (int)r);
        gIn = 0;
    }
    return r;
}

/* ---- JSON 只读观察：原始字节预筛，命中才解析打印，绝不改值 ---- */

static id (*o_json)(id, SEL, id, unsigned long, id *) = NULL;

static const char *kNeedle[] = {
    "cheatlimit", "maxcheat", "cheatcount",
    "isvip", "\"vip\"", "tier", "member", "premium",
    "entitle", "subscri", "grant", NULL
};

static int byteHit(const void *b, size_t n) {
    int i;
    for (i = 0; kNeedle[i]; i++) {
        const char *nd = kNeedle[i];
        size_t nl = strlen(nd), j;
        if (nl > n) continue;
        for (j = 0; j + nl <= n; j++) {
            if (strncasecmp((const char *)b + j, nd, nl) == 0) return 1;
        }
    }
    return 0;
}

static id h_json(id self, SEL _cmd, id data, unsigned long opt, id *err) {
    int hit = 0;
    id r;

    if (data && [data isKindOfClass:[NSData class]]) {
        const void *b = [(NSData *)data bytes];
        size_t n = [(NSData *)data length];
        if (b && n > 12 && n < 2000000) hit = byteHit(b, n);
    }

    r = o_json ? o_json(self, _cmd, data, opt, err) : nil;

    if (!hit || !r || gIn) return r;
    if (![r isKindOfClass:[NSDictionary class]] && ![r isKindOfClass:[NSArray class]]) return r;

    gIn = 1;
    @try {
        NSMutableArray *stack = [NSMutableArray arrayWithObject:r];
        int shown = 0;
        while ([stack count] > 0 && shown < 14) {
            id cur = [stack lastObject];
            [stack removeLastObject];

            if ([cur isKindOfClass:[NSDictionary class]]) {
                NSDictionary *d = (NSDictionary *)cur;
                for (id k in [d allKeys]) {
                    if (shown >= 14) break;
                    const char *ks = KS(k);
                    if (!ks || noise(ks)) continue;
                    if (!isVipWord(ks) && !ciHas(ks, "cheat")) continue;
                    L("[J] %s = %s", ks, VS([d objectForKey:k]));
                    shown++;
                }
            }
            for (id v in ([cur isKindOfClass:[NSArray class]] ? (NSArray *)cur : @[])) {
                if ([v isKindOfClass:[NSDictionary class]] || [v isKindOfClass:[NSArray class]]) {
                    [stack addObject:v];
                }
            }
        }
        if (shown == 0) L("[J] payload hit, no key matched");
    } @catch (id e) {
        L("[J] scan err");
    }
    gIn = 0;
    return r;
}

/* ---- 启动后 dump 一次 UserDefaults 里的会员相关键 ---- */

static void dumpVipKeys(void) {
    id d;
    NSDictionary *dict;
    NSArray *keys;
    NSUInteger i, n;
    int shown = 0;

    d = call0(CLS("NSUserDefaults"), "standardUserDefaults");
    if (!d) { L("[dump] no defaults"); return; }

    dict = call0(d, "dictionaryRepresentation");
    if (![dict isKindOfClass:[NSDictionary class]]) { L("[dump] no dict"); return; }

    keys = [dict allKeys];
    n = [keys count];
    L("[dump] keys=%lu", (unsigned long)n);

    for (i = 0; i < n && shown < 12; i++) {
        const char *k = KS([keys objectAtIndex:i]);
        if (!k || strlen(k) > 45 || noise(k)) continue;
        if (!isVipWord(k)) continue;
        L("[K] %s = %s", k, VS([dict objectForKey:[keys objectAtIndex:i]]));
        shown++;
    }
    if (shown == 0) L("[dump] no member key");
    gDirty = 1;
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

static void hookCls(Class c, const char *sn, IMP imp, IMP *old) {
    Method m;
    if (!c || !sn) return;
    m = class_getClassMethod(c, S(sn));
    if (m) {
        *old = method_setImplementation(m, imp);
        L("[hook] %s ok", sn);
    } else {
        L("[hook] %s MISS", sn);
    }
}

static void installAll(void) {
    Class ud, js;

    buildOverlay();
    L("=== igpremium v3.18 ===");

    ud = objc_getClass("NSUserDefaults");
    if (ud) {
        hookIns(ud, "objectForKey:",  (IMP)h_obj,  (IMP *)&o_obj);
        hookIns(ud, "integerForKey:", (IMP)h_int,  (IMP *)&o_int);
        hookIns(ud, "boolForKey:",    (IMP)h_bool, (IMP *)&o_bool);
    }

    js = objc_getClass("NSJSONSerialization");
    if (js) {
        hookCls(js, "JSONObjectWithData:options:error:", (IMP)h_json, (IMP *)&o_json);
    }

    L("[ready] read-only, no forcing");
    showText();

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        dumpVipKeys();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            dumpVipKeys();
        });
    });
}

__attribute__((constructor))
static void init_all(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        installAll();
        heartbeat();
    });
}
