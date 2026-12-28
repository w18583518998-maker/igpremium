// igpremium v3.20  JSON snippet dump (self-contained rect)
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <stdarg.h>
#include <string.h>
#include <strings.h>
#include <stdio.h>

// ===================== 自带矩形类型（不依赖 CoreGraphics 头） =====================
typedef struct { double x, y; } ZPoint;
typedef struct { double width, height; } ZSize;
typedef struct { ZPoint origin; ZSize size; } ZRect;

static inline ZRect ZMakeRect(double x, double y, double w, double h) {
    ZRect r;
    r.origin.x = x; r.origin.y = y;
    r.size.width = w; r.size.height = h;
    return r;
}

// ===================== 日志缓冲 =====================
static char   gBuf[6000];
static size_t gLen = 0;
static volatile int gDirty = 0;
static id     gTV = nil;

static void L(const char *fmt, ...) {
    char tmp[512];
    va_list ap; va_start(ap, fmt);
    vsnprintf(tmp, sizeof(tmp), fmt, ap);
    va_end(ap);
    size_t n = strlen(tmp);
    const size_t KEEP = 1400;
    if (gLen + n + 2 >= sizeof(gBuf)) {
        memmove(gBuf, gBuf + (gLen - KEEP), KEEP);
        gLen = KEEP;
    }
    memcpy(gBuf + gLen, tmp, n);
    gLen += n;
    gBuf[gLen++] = '\n';
    gBuf[gLen] = 0;
    gDirty = 1;
}

static const char *KS(id o) {
    if (!o) return "";
    if ([o isKindOfClass:[NSString class]]) return [(NSString *)o UTF8String];
    return "";
}

// ===================== 关键词表 =====================
static const char *kNeedle[] = {
    "cheatlimit", "cheat_limit", "cheat-limit",
    "\"vip\"", "\"VIP\"", "isvip", "is_vip", "vipstatus",
    "\"tier\"", "\"member\"", "\"premium\"",
    "entitlement", "entitle", "subscri",
    "\"grant\"", "\"plan\"",
    "\"limit\"", "cheat_count", "maxcheat",
    NULL
};

static int matchNeedle(const char *p, size_t len) {
    for (int i = 0; kNeedle[i]; i++) {
        const char *k = kNeedle[i];
        size_t kl = strlen(k);
        if (kl > len) continue;
        for (size_t o = 0; o + kl <= len; o++) {
            if (memcmp(p + o, k, kl) == 0) return i;
        }
    }
    return -1;
}

// ===================== 命中上下文 dump =====================
static int gJCnt = 0;

static void dumpHit(const char *p, size_t len, int idx) {
    if (gJCnt >= 24) return;
    gJCnt++;
    const char *k = kNeedle[idx];
    size_t kl = strlen(k);
    size_t pos = 0;
    for (size_t o = 0; o + kl <= len; o++) {
        if (memcmp(p + o, k, kl) == 0) { pos = o; break; }
    }
    size_t s = (pos > 36) ? pos - 36 : 0;
    size_t e = pos + kl + 76; if (e > len) e = len;
    char snip[160];
    size_t sl = e - s;
    if (sl > sizeof(snip) - 1) sl = sizeof(snip) - 1;
    memcpy(snip, p + s, sl);
    snip[sl] = 0;
    for (size_t i = 0; i < sl; i++) {
        unsigned char c = (unsigned char)snip[i];
        if (c < 32 || c == 127) snip[i] = ' ';
    }
    L("[H%d] @%lu %s", idx, (unsigned long)pos, snip);
}

static BOOL noise(const char *k) {
    if (!k) return YES;
    const char *bad[] = {
        "uniquePageGroup","AdTracking","limit_trk","cache_size",
        "AppleLanguages","AppleLocale","NSGlobalDomain","WebKit",
        "GPP","TCF","Consent","firebase","gads","com.google", NULL
    };
    for (int i = 0; bad[i]; i++) if (strstr(k, bad[i])) return YES;
    return NO;
}

// ===================== Hook: UserDefaults 读 =====================
static id (*orig_obj)(id, SEL, NSString *);
static id hook_obj(id self, SEL _cmd, NSString *key) {
    id v = orig_obj(self, _cmd, key);
    const char *k = KS(key);
    if (k && *k && !noise(k)) {
        if ([v isKindOfClass:[NSNumber class]]) {
            L("[Rb] %s = %s", k, [[(NSNumber *)v stringValue] UTF8String]);
        } else if ([v isKindOfClass:[NSString class]]) {
            NSString *s = (NSString *)v;
            if ([s length] > 48) s = [s substringToIndex:48];
            L("[Rb] %s = %s", k, [s UTF8String]);
        }
    }
    return v;
}

static long (*orig_int)(id, SEL, NSString *);
static long hook_int(id self, SEL _cmd, NSString *key) {
    long v = orig_int(self, _cmd, key);
    const char *k = KS(key);
    if (k && *k && !noise(k)) L("[Ri] %s = %ld", k, v);
    return v;
}

static BOOL (*orig_bool)(id, SEL, NSString *);
static BOOL hook_bool(id self, SEL _cmd, NSString *key) {
    BOOL v = orig_bool(self, _cmd, key);
    const char *k = KS(key);
    if (k && *k && !noise(k)) L("[Rf] %s = %d", k, (int)v);
    return v;
}

// ===================== Hook: JSON 原始字节 =====================
static id (*orig_json)(id, SEL, NSData *, NSJSONReadingOptions, NSError **);
static id hook_json(id self, SEL _cmd, NSData *d, NSJSONReadingOptions opt, NSError **err) {
    id r = orig_json(self, _cmd, d, opt, err);
    if ([d isKindOfClass:[NSData class]] && [d length] > 0) {
        const char *p = (const char *)[d bytes];
        size_t len = (size_t)[d length];
        int idx = matchNeedle(p, len);
        if (idx >= 0) {
            L("[J] hit '%s' len=%lu", kNeedle[idx], (unsigned long)len);
            dumpHit(p, len, idx);
        }
    }
    return r;
}

// ===================== UserDefaults 会员键扫描 =====================
static void dumpVipKeys(void) {
    NSUserDefaults *u = [NSUserDefaults standardUserDefaults];
    NSDictionary *all = [u dictionaryRepresentation];
    L("[dump] keys=%lu", (unsigned long)[all count]);
    int n = 0;
    for (NSString *k in all) {
        const char *ck = [k UTF8String];
        if (!ck || noise(ck)) continue;
        BOOL hit = NO;
        const char *words[] = {"vip","member","entitle","premium","tier","subscri","cheatlimit","purchase","pro_",NULL};
        for (int i = 0; words[i]; i++) if (strcasestr(ck, words[i])) { hit = YES; break; }
        if (!hit) continue;
        id v = all[k];
        if ([v isKindOfClass:[NSNumber class]]) {
            L("[K] %s = %s", ck, [[(NSNumber *)v stringValue] UTF8String]);
        } else if ([v isKindOfClass:[NSString class]]) {
            L("[K] %s = %s", ck, [(NSString *)v UTF8String]);
        } else {
            L("[K] %s = <%s>", ck, class_getName([v class]));
        }
        if (++n >= 12) break;
    }
    if (n == 0) L("[dump] no member key");
}

// ===================== 浮层 =====================
static void pushTV(void) {
    if (!gTV || !gDirty) return;
    gDirty = 0;
    NSString *s = [NSString stringWithUTF8String:gBuf];
    if (!s) return;
    @try {
        [gTV performSelectorOnMainThread:@selector(setText:) withObject:s waitUntilDone:NO];
    } @catch (id e) {}
}

static void makeOverlay(void) {
    Class wc = NSClassFromString(@"UIWindow");
    Class vc = NSClassFromString(@"UIViewController");
    Class vw = NSClassFromString(@"UIView");
    Class la = NSClassFromString(@"UILabel");
    Class fo = NSClassFromString(@"UIFont");
    Class co = NSClassFromString(@"UIColor");
    if (!wc || !vc || !vw || !la) return;

    ZRect wf = ZMakeRect(0, 70, 360, 240);
    ZRect lf = ZMakeRect(4, 4, 352, 232);

    id w = ((id (*)(id, SEL, ZRect))objc_msgSend)([wc alloc], @selector(initWithFrame:), wf);
    if (!w) return;
    id rt = ((id (*)(id, SEL))objc_msgSend)([vc alloc], @selector(init));
    ((void (*)(id, SEL, id))objc_msgSend)(w, @selector(setRootViewController:), rt);

    id rv = ((id (*)(id, SEL, ZRect))objc_msgSend)([vw alloc], @selector(initWithFrame:), lf);
    if (rv) ((void (*)(id, SEL, id))objc_msgSend)(rt, @selector(setView:), rv);

    id lb = ((id (*)(id, SEL, ZRect))objc_msgSend)([la alloc], @selector(initWithFrame:), lf);
    if (!lb) return;

    if (fo) {
        id f = ((id (*)(id, SEL, double))objc_msgSend)(fo, @selector(systemFontOfSize:), 9.5);
        if (f) ((void (*)(id, SEL, id))objc_msgSend)(lb, @selector(setFont:), f);
    }
    ((void (*)(id, SEL, long))objc_msgSend)(lb, @selector(setNumberOfLines:), 0);

    if (co) {
        id bc = ((id (*)(id, SEL, double, double))objc_msgSend)(co, @selector(colorWithWhite:alpha:), 0.0, 0.95);
        if (bc) ((void (*)(id, SEL, id))objc_msgSend)(lb, @selector(setTextColor:), bc);
    }

    ((void (*)(id, SEL, id))objc_msgSend)(rv, @selector(addSubview:), lb);
    ((void (*)(id, SEL, BOOL))objc_msgSend)(w, @selector(setHidden:), NO);

    gTV = lb;
    L("=== igpremium v3.20 ===");
}

// ===================== 安装 =====================
static void installAll(void) {
    makeOverlay();

    Class ud = NSClassFromString(@"NSUserDefaults");
    if (ud) {
        Method m;
        m = class_getInstanceMethod(ud, @selector(objectForKey:));
        if (m) { orig_obj = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)hook_obj); L("[hook] objectForKey: ok"); }
        m = class_getInstanceMethod(ud, @selector(integerForKey:));
        if (m) { orig_int = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)hook_int); L("[hook] integerForKey: ok"); }
        m = class_getInstanceMethod(ud, @selector(boolForKey:));
        if (m) { orig_bool = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)hook_bool); L("[hook] boolForKey: ok"); }
    }

    Class js = NSClassFromString(@"NSJSONSerialization");
    if (js) {
        Method m = class_getClassMethod(js, @selector(JSONObjectWithData:options:error:));
        if (m) { orig_json = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)hook_json); L("[hook] JSON ok"); }
    }

    L("[ready] v3.20 snippet dump");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ dumpVipKeys(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(9 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ dumpVipKeys(); });
}

static void heartbeat(void) {
    static int t = 0;
    t++;
    pushTV();
    if (t < 300) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ heartbeat(); });
    }
}

__attribute__((constructor)) static void ctor(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ installAll(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ heartbeat(); });
}
