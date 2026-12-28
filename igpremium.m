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

static int noise(const char *k) {
    if (!k) return 1;
    if (ciHas(k, "uniquePageGroup")) return 1;
    if (ciHas(k, "AdTracking")) return 1;
    if (ciHas(k, "limit_trk")) return 1;
    if (ciHas(k, "cache_size")) return 1;
    if (ciHas(k, "AppleLanguages")) return 1;
    if (ciHas(k, "AppleLocale")) return 1;
    if (ciHas(k, "NSGlobalDomain")) return 1;
    if (ciHas(k, "AKLast")) return 1;
    if (ciHas(k, "WebKit")) return 1;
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
    if ([v isKindOfClass:[NSString class]])
        return [(NSString *)v UTF8String];
    if ([v isKindOfClass:[NSArray class]])
        return [[NSString stringWithFormat:@"array(%lu)",
            (unsigned long)[(NSArray *)v count]] UTF8String];
    if ([v isKindOfClass:[NSDictionary class]])
        return [[NSString stringWithFormat:@"dict(%lu)",
            (unsigned long)[(NSDictionary *)v count]] UTF8String];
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
    if (gLen + n + 2 >= sizeof(gBuf)) {
        keep = 2500;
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

/* ---------- NSUserDefaults ---------- */

static id (*o_obj)(id, SEL, id) = NULL;
static NSInteger (*o_int)(id, SEL, id) = NULL;
static BOOL (*o_bool)(id, SEL, id) = NULL;
static id (*o_arr)(id, SEL, id) = NULL;
static id (*o_sarr)(id, SEL, id) = NULL;
static id (*o_dict)(id, SEL, id) = NULL;
static void (*o_setObj)(id, SEL, id, id) = NULL;
static void (*o_setInt)(id, SEL, NSInteger, id) = NULL;
static void (*o_setBool)(id, SEL, BOOL, id) = NULL;

static void logKey(const char *tag, const char *k, const char *v) {
    if (!k || gIn) return;
    if (noise(k)) return;
    if (strlen(k) > 70) return;
    gIn = 1;
    L("%s %s = %s", tag, k, v ? v : "(?)");
    gIn = 0;
}

static id h_obj(id self, SEL _cmd, id key) {
    id r = o_obj ? o_obj(self, _cmd, key) : nil;
    const char *k = KS(key);
    if (isCL(k)) {
        L("[CL-R] %s = %s -> 999999", k, VS(r));
        return [NSNumber numberWithInt:999999];
    }
    logKey("[R]", k, VS(r));
    return r;
}

static NSInteger h_int(id self, SEL _cmd, id key) {
    NSInteger r = o_int ? o_int(self, _cmd, key) : 0;
    const char *k = KS(key);
    if (isCL(k)) {
        L("[CL-R] %s = %ld -> 999999", k, (long)r);
        return 999999;
    }
    logKey("[Ri]", k, [[NSString stringWithFormat:@"%ld", (long)r] UTF8String]);
    return r;
}

static BOOL h_bool(id self, SEL _cmd, id key) {
    BOOL r = o_bool ? o_bool(self, _cmd, key) : NO;
    const char *k = KS(key);
    if (isCL(k)) {
        L("[CL-R] %s = %d -> YES", k, (int)r);
        return YES;
    }
    logKey("[Rb]", k, (int)r ? "1" : "0");
    return r;
}

static id h_arr(id self, SEL _cmd, id key) {
    id r = o_arr ? o_arr(self, _cmd, key) : nil;
    logKey("[Ra]", KS(key), VS(r));
    return r;
}

static id h_sarr(id self, SEL _cmd, id key) {
    id r = o_sarr ? o_sarr(self, _cmd, key) : nil;
    logKey("[Rs]", KS(key), VS(r));
    return r;
}

static id h_dict(id self, SEL _cmd, id key) {
    id r = o_dict ? o_dict(self, _cmd, key) : nil;
    logKey("[Rd]", KS(key), VS(r));
    return r;
}

static void h_setObj(id self, SEL _cmd, id obj, id key) {
    const char *k = KS(key);
    if (!gIn) {
        gIn = 1;
        if (isCL(k)) L("[CL-W] %s = %s", k ? k : "?", VS(obj));
        else logKey("[W]", k, VS(obj));
        gIn = 0;
    }
    if (o_setObj) o_setObj(self, _cmd, obj, key);
}

static void h_setInt(id self, SEL _cmd, NSInteger v, id key) {
    const char *k = KS(key);
    if (!gIn) {
        gIn = 1;
        if (isCL(k)) L("[CL-W] %s = %ld", k ? k : "?", (long)v);
        else logKey("[Wi]", k, [[NSString stringWithFormat:@"%ld", (long)v] UTF8String]);
        gIn = 0;
    }
    if (o_setInt) o_setInt(self, _cmd, v, key);
}

static void h_setBool(id self, SEL _cmd, BOOL v, id key) {
    const char *k = KS(key);
    if (!gIn) {
        gIn = 1;
        if (isCL(k)) L("[CL-W] %s = %d", k ? k : "?", (int)v);
        else logKey("[Wb]", k, v ? "1" : "0");
        gIn = 0;
    }
    if (o_setBool) o_setBool(self, _cmd, v, key);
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
    L("=== igpremium v3.15 ===");

    ud = objc_getClass("NSUserDefaults");
    if (ud) {
        hookIns(ud, "objectForKey:",        (IMP)h_obj,     (IMP *)&o_obj);
        hookIns(ud, "integerForKey:",       (IMP)h_int,     (IMP *)&o_int);
        hookIns(ud, "boolForKey:",          (IMP)h_bool,    (IMP *)&o_bool);
        hookIns(ud, "arrayForKey:",         (IMP)h_arr,     (IMP *)&o_arr);
        hookIns(ud, "stringArrayForKey:",   (IMP)h_sarr,    (IMP *)&o_sarr);
        hookIns(ud, "dictionaryForKey:",    (IMP)h_dict,    (IMP *)&o_dict);
        hookIns(ud, "setObject:forKey:",    (IMP)h_setObj,  (IMP *)&o_setObj);
        hookIns(ud, "setInteger:forKey:",   (IMP)h_setInt,  (IMP *)&o_setInt);
        hookIns(ud, "setBool:forKey:",      (IMP)h_setBool, (IMP *)&o_setBool);
    } else {
        L("[hook] NSUserDefaults MISS");
    }

    L("[ready] toggle a cheat now");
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
