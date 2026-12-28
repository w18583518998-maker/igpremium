// igpremium v3.21  overlay on keyWindow
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <stdarg.h>
#include <string.h>
#include <strings.h>
#include <stdio.h>

// ===================== 自带矩形（不依赖 CoreGraphics） =====================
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
static volatile int gDirty = 1;
static id     gLabel = nil;
static id     gWin = nil;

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

// ===================== Hook: UserDefaults =====================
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

// ===================== Hook: JSON =====================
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

// ===================== 取主窗口 =====================
static id pickWindow(void) {
    Class appc = NSClassFromString(@"UIApplication");
    if (!appc) return nil;
    id app = ((id (*)(id, SEL))objc_msgSend)(appc, @selector(sharedApplication));
    if (!app) return nil;

    id w = ((id (*)(id, SEL))objc_msgSend)(app, @selector(keyWindow));
    if (w) return w;

    id wins = ((id (*)(id, SEL))objc_msgSend)(app, @selector(windows));
    if (wins && [wins respondsToSelector:@selector(count)] && [wins count] > 0) {
        id f = [wins objectAtIndex:0];
        if (f) return f;
    }
    return nil;
}

// ===================== 挂浮层：直接挂到 keyWindow 上 =====================
static void attachOverlay(void) {
    if (gLabel) return;

    id w = pickWindow();
    if (!w) return;

    Class la = NSClassFromString(@"UILabel");
    Class fo = NSClassFromString(@"UIFont");
    Class co = NSClassFromString(@"UIColor");
    if (!la) return;

    id lb = ((id (*)(id, SEL))objc_msgSend)([la alloc], @selector(init));
    if (!lb) return;

    ((void (*)(id, SEL, ZRect))objc_msgSend)(lb, @selector(setFrame:), ZMakeRect(8, 74, 344, 246));

    if (fo) {
        id f = ((id (*)(id, SEL, double))objc_msgSend)(fo, @selector(systemFontOfSize:), 9.0);
        if (f) ((void (*)(id, SEL, id))objc_msgSend)(lb, @selector(setFont:), f);
    }

    ((void (*)(id, SEL, long))objc_msgSend)(lb, @selector(setNumberOfLines:), 0);

    if (co) {
        id bg = ((id (*)(id, SEL, double, double))objc_msgSend)(co, @selector(colorWithWhite:alpha:), 1.0, 0.82);
        if (bg) ((void (*)(id, SEL, id))objc_msgSend)(lb, @selector(setBackgroundColor:), bg);
        id fg = ((id (*)(id, SEL, double, double))objc_msgSend)(co, @selector(colorWithWhite:alpha:), 0.0, 1.0);
        if (fg) ((void (*)(id, SEL, id))objc_msgSend)(lb, @selector(setTextColor:), fg);
    }

    // 触摸穿透，别挡游戏操作
    ((void (*)(id, SEL, BOOL))objc_msgSend)(lb, @selector(setUserInteractionEnabled:), NO);

    // 先塞占位文字，保证第一帧就能看到框
    NSString *ph = @"=== igpremium v3.21 ===\n[overlay] attached";
    ((void (*)(id, SEL, id))objc_msgSend)(lb, @selector(setText:), ph);

    ((void (*)(id, SEL, id))objc_msgSend)(w, @selector(addSubview:), lb);
    if ([w respondsToSelector:@selector(bringSubviewToFront:)])
        ((void (*)(id, SEL, id))objc_msgSend)(w, @selector(bringSubviewToFront:), lb);

    gWin = w;
    gLabel = lb;

    // 把缓冲区已有的内容立刻刷上去
    NSString *s = [NSString stringWithUTF8String:gBuf];
    if (s) ((void (*)(id, SEL, id))objc_msgSend)(lb, @selector(setText:), s);
}

static void pushTV(void) {
    if (!gLabel) return;
    if (!gDirty) return;
    gDirty = 0;
    NSString *s = [NSString stringWithUTF8String:gBuf];
    if (!s) return;
    ((void (*)(id, SEL, id))objc_msgSend)(gLabel, @selector(setText:), s);
    if (gWin && [gWin respondsToSelector:@selector(bringSubviewToFront:)])
        ((void (*)(id, SEL, id))objc_msgSend)(gWin, @selector(bringSubviewToFront:), gLabel);
}

// ===================== 安装 =====================
static void installAll(void) {
    Class ud = NSClassFromString(@"NSUserDefaults");
    if (ud) {
        Method m;
        m = class_getInstanceMethod(ud, @selector(objectForKey:));
        if (m) { orig_obj = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)hook_obj); }
        m = class_getInstanceMethod(ud, @selector(integerForKey:));
        if (m) { orig_int = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)hook_int); }
        m = class_getInstanceMethod(ud, @selector(boolForKey:));
        if (m) { orig_bool = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)hook_bool); }
    }

    Class js = NSClassFromString(@"NSJSONSerialization");
    if (js) {
        Method m = class_getClassMethod(js, @selector(JSONObjectWithData:options:error:));
        if (m) { orig_json = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)hook_json); }
    }

    L("=== igpremium v3.21 ===");
    L("[hook] ud + json done");

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ dumpVipKeys(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(9 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ dumpVipKeys(); });
}

static void heartbeat(void) {
    static int t = 0;
    t++;
    if (!gLabel) attachOverlay();   // 拿不到窗口就一直重试
    pushTV();
    if (t < 400) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ heartbeat(); });
    }
}

__attribute__((constructor)) static void ctor(void) {
    L("[ctor] loaded");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ installAll(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ heartbeat(); });
}
