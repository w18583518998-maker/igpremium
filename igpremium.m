// igpremium v3.23  force index-switch on
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <stdarg.h>
#include <string.h>
#include <strings.h>
#include <stdio.h>

typedef struct { double x, y; } ZPoint;
typedef struct { double width, height; } ZSize;
typedef struct { ZPoint origin; ZSize size; } ZRect;

static inline ZRect ZMakeRect(double x, double y, double w, double h) {
    ZRect r;
    r.origin.x = x; r.origin.y = y;
    r.size.width = w; r.size.height = h;
    return r;
}

// ===================== 双缓冲日志 =====================
static char   gMBuf[2600]; static size_t gMLen = 0;
static char   gNBuf[800];  static size_t gNLen = 0;
static char   gOut[4000];
static volatile int gDirty = 1;
static id     gLabel = nil;
static id     gWin = nil;
static volatile int gForce = 0;

static void vput(char *buf, size_t cap, size_t *plen, const char *fmt, va_list ap) {
    char tmp[384];
    vsnprintf(tmp, sizeof(tmp), fmt, ap);
    size_t n = strlen(tmp);
    if (*plen + n + 2 >= cap) {
        size_t keep = cap - 700;
        if (keep > *plen) keep = *plen;
        memmove(buf, buf + (*plen - keep), keep);
        *plen = keep;
        if (*plen + n + 2 >= cap) {
            if (n > cap - 2) n = cap - 2;
            memcpy(buf, tmp, n);
            *plen = n;
            buf[n] = 0;
            return;
        }
    }
    memcpy(buf + *plen, tmp, n);
    *plen += n;
    buf[(*plen)++] = '\n';
    buf[*plen] = 0;
}

static void M(const char *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    vput(gMBuf, sizeof(gMBuf), &gMLen, fmt, ap);
    va_end(ap);
    gDirty = 1;
}

static void N(const char *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    vput(gNBuf, sizeof(gNBuf), &gNLen, fmt, ap);
    va_end(ap);
    gDirty = 1;
}

static const char *KS(id o) {
    if (!o) return "";
    if ([o isKindOfClass:[NSString class]]) return [(NSString *)o UTF8String];
    return "";
}

// ===================== 键分类 =====================
// kGod-switch 这类菜单键（k + 大写字母开头）→ 噪声缓冲
static BOOL isMenuKey(const char *k) {
    if (!k || k[0] != 'k') return NO;
    return (k[1] >= 'A' && k[1] <= 'Z');
}

// 含数字且带 switch 的键 → cheat 索引开关，强制目标
static BOOL isIndexSwitch(const char *k) {
    if (!k || !*k) return NO;
    const char *s = strstr(k, "switch");
    if (!s) s = strstr(k, "Switch");
    if (!s) return NO;
    for (const char *p = k; p < s; p++)
        if (*p >= '0' && *p <= '9') return YES;
    return NO;
}

static BOOL noise(const char *k) {
    if (!k) return YES;
    const char *bad[] = {
        "uniquePageGroup","AdTracking","limit_trk","cache_size",
        "AppleLanguages","AppleLocale","NSGlobalDomain","WebKit",
        "GPP","TCF","Consent","firebase","gads","com.google",
        "AppLovin","applovin","MTGCache","Solarum", NULL
    };
    for (int i = 0; bad[i]; i++) if (strstr(k, bad[i])) return YES;
    return NO;
}

// 同一个键只打一次
static char gSeen[40][28]; static int gSeenN = 0;
static BOOL seenOnce(const char *k) {
    for (int i = 0; i < gSeenN; i++) if (strcmp(gSeen[i], k) == 0) return YES;
    if (gSeenN < 40) { strncpy(gSeen[gSeenN], k, 27); gSeen[gSeenN][27] = 0; gSeenN++; }
    return NO;
}

// ===================== JSON 关键词 =====================
static const char *kNeedle[] = {
    "cheatlimit", "cheatLimit", "cheat_limit", "cheat-limit",
    "\"vip\"", "\"VIP\"", "isvip", "isVip", "vipstatus",
    "\"tier\"", "\"member\"", "\"premium\"",
    "entitlement", "entitle", "subscri",
    "\"grant\"", "\"plan\"", "cheat_count", "maxcheat",
    NULL
};

static int matchNeedle(const char *p, size_t len, size_t *outPos) {
    for (int i = 0; kNeedle[i]; i++) {
        const char *k = kNeedle[i];
        size_t kl = strlen(k);
        if (kl > len) continue;
        for (size_t o = 0; o + kl <= len; o++) {
            if (memcmp(p + o, k, kl) == 0) { if (outPos) *outPos = o; return i; }
        }
    }
    return -1;
}

static int gJCnt = 0;
static void dumpHit(const char *p, size_t len, int idx, size_t pos) {
    if (gJCnt >= 12) return;
    gJCnt++;
    size_t s = (pos > 30) ? pos - 30 : 0;
    size_t e = pos + 90; if (e > len) e = len;
    char snip[140];
    size_t sl = e - s;
    if (sl > sizeof(snip) - 1) sl = sizeof(snip) - 1;
    memcpy(snip, p + s, sl);
    snip[sl] = 0;
    for (size_t i = 0; i < sl; i++) {
        unsigned char c = (unsigned char)snip[i];
        if (c < 32 || c == 127) snip[i] = ' ';
    }
    M("[H%d] %s", idx, snip);
}

// ===================== Hook: 读 UserDefaults =====================
static id (*orig_obj)(id, SEL, NSString *);
static id hook_obj(id self, SEL _cmd, NSString *key) {
    id v = orig_obj(self, _cmd, key);
    const char *k = KS(key);
    if (!k || !*k) return v;

    if (gForce && isIndexSwitch(k)) {
        if ([v isKindOfClass:[NSNumber class]] && [(NSNumber *)v boolValue]) return v;
        if (!seenOnce(k)) M("[F] %s -> 1 (was %s)", k, v ? "0" : "nil");
        return [NSNumber numberWithBool:YES];
    }

    if (!noise(k)) {
        BOOL menu = isMenuKey(k);
        if ([v isKindOfClass:[NSNumber class]]) {
            const char *s = [[(NSNumber *)v stringValue] UTF8String];
            if (menu) N("[Rb] %s = %s", k, s); else M("[Rb] %s = %s", k, s);
        } else if ([v isKindOfClass:[NSString class]]) {
            NSString *t = (NSString *)v;
            if ([t length] > 40) t = [t substringToIndex:40];
            const char *s = [t UTF8String];
            if (menu) N("[Rb] %s = %s", k, s); else M("[Rb] %s = %s", k, s);
        }
    }
    return v;
}

static long (*orig_int)(id, SEL, NSString *);
static long hook_int(id self, SEL _cmd, NSString *key) {
    long v = orig_int(self, _cmd, key);
    const char *k = KS(key);
    if (!k || !*k) return v;
    if (gForce && isIndexSwitch(k)) {
        if (v != 0) return v;
        if (!seenOnce(k)) M("[F] %s -> 1 (i)", k);
        return 1;
    }
    if (!noise(k)) {
        if (isMenuKey(k)) N("[Ri] %s = %ld", k, v); else M("[Ri] %s = %ld", k, v);
    }
    return v;
}

static BOOL (*orig_bool)(id, SEL, NSString *);
static BOOL hook_bool(id self, SEL _cmd, NSString *key) {
    BOOL v = orig_bool(self, _cmd, key);
    const char *k = KS(key);
    if (!k || !*k) return v;
    if (gForce && isIndexSwitch(k)) {
        if (v) return v;
        if (!seenOnce(k)) M("[F] %s -> 1 (b)", k);
        return YES;
    }
    if (!noise(k)) {
        if (isMenuKey(k)) N("[Rf] %s = %d", k, (int)v); else M("[Rf] %s = %d", k, (int)v);
    }
    return v;
}

// ===================== Hook: 写 UserDefaults =====================
static void (*orig_setobj)(id, SEL, id, NSString *);
static void hook_setobj(id self, SEL _cmd, id v, NSString *key) {
    const char *k = KS(key);
    if (k && *k && !noise(k) && !isMenuKey(k)) M("[W] obj %s", k);
    if (gForce && k && isIndexSwitch(k)) {
        orig_setobj(self, _cmd, [NSNumber numberWithBool:YES], key);
        return;
    }
    orig_setobj(self, _cmd, v, key);
}

static void (*orig_setbool)(id, SEL, BOOL, NSString *);
static void hook_setbool(id self, SEL _cmd, BOOL v, NSString *key) {
    const char *k = KS(key);
    if (k && *k && !noise(k)) {
        if (isMenuKey(k)) N("[Wf] %s = %d", k, (int)v); else M("[Wf] %s = %d", k, (int)v);
    }
    if (gForce && k && isIndexSwitch(k)) { orig_setbool(self, _cmd, YES, key); return; }
    orig_setbool(self, _cmd, v, key);
}

static void (*orig_setint)(id, SEL, long, NSString *);
static void hook_setint(id self, SEL _cmd, long v, NSString *key) {
    const char *k = KS(key);
    if (k && *k && !noise(k)) {
        if (isMenuKey(k)) N("[Wi] %s = %ld", k, v); else M("[Wi] %s = %ld", k, v);
    }
    if (gForce && k && isIndexSwitch(k)) { orig_setint(self, _cmd, 1, key); return; }
    orig_setint(self, _cmd, v, key);
}

// ===================== Hook: JSON =====================
static id (*orig_json)(id, SEL, NSData *, NSJSONReadingOptions, NSError **);
static id hook_json(id self, SEL _cmd, NSData *d, NSJSONReadingOptions opt, NSError **err) {
    id r = orig_json(self, _cmd, d, opt, err);
    if ([d isKindOfClass:[NSData class]] && [d length] > 0) {
        const char *p = (const char *)[d bytes];
        size_t len = (size_t)[d length];
        size_t pos = 0;
        int idx = matchNeedle(p, len, &pos);
        if (idx >= 0) {
            M("[J] hit '%s' len=%lu @%lu", kNeedle[idx], (unsigned long)len, (unsigned long)pos);
            dumpHit(p, len, idx, pos);
        }
    }
    return r;
}

// ===================== Hook: 所有弹窗文案 =====================
static id (*orig_alertInit)(id, SEL, NSString *, NSString *, long);
static id hook_alertInit(id self, SEL _cmd, NSString *title, NSString *msg, long style) {
    const char *t = KS(title), *m = KS(msg);
    if (*t || *m) M("[U] %s | %s", t, m);
    return orig_alertInit(self, _cmd, title, msg, style);
}

static id (*orig_alertCls)(id, SEL, NSString *, NSString *, long);
static id hook_alertCls(id self, SEL _cmd, NSString *title, NSString *msg, long style) {
    const char *t = KS(title), *m = KS(msg);
    if (*t || *m) M("[U2] %s | %s", t, m);
    return orig_alertCls(self, _cmd, title, msg, style);
}

// ===================== 会员键扫描 =====================
static void dumpVipKeys(void) {
    NSUserDefaults *u = [NSUserDefaults standardUserDefaults];
    NSDictionary *all = [u dictionaryRepresentation];
    M("[dump] keys=%lu force=%d", (unsigned long)[all count], gForce);
    int n = 0;
    for (NSString *k in all) {
        const char *ck = [k UTF8String];
        if (!ck || noise(ck)) continue;
        BOOL hit = NO;
        const char *words[] = {"vip","member","entitle","premium","tier","subscri","cheatlimit","purchase","pro_","access",NULL};
        for (int i = 0; words[i]; i++) if (strcasestr(ck, words[i])) { hit = YES; break; }
        if (!hit) continue;
        id v = all[k];
        if ([v isKindOfClass:[NSNumber class]])      M("[K] %s = %s", ck, [[(NSNumber *)v stringValue] UTF8String]);
        else if ([v isKindOfClass:[NSString class]]) M("[K] %s = %s", ck, [(NSString *)v UTF8String]);
        else                                         M("[K] %s = <%s>", ck, class_getName([v class]));
        if (++n >= 8) break;
    }
    if (n == 0) M("[dump] no member key");
}

// ===================== 浮层 =====================
static id pickWindow(void) {
    Class appc = NSClassFromString(@"UIApplication");
    if (!appc) return nil;
    id app = ((id (*)(id, SEL))objc_msgSend)(appc, @selector(sharedApplication));
    if (!app) return nil;
    id w = ((id (*)(id, SEL))objc_msgSend)(app, @selector(keyWindow));
    if (w) return w;
    id wins = ((id (*)(id, SEL))objc_msgSend)(app, @selector(windows));
    if (wins && [wins respondsToSelector:@selector(count)] && [wins count] > 0)
        return [wins objectAtIndex:0];
    return nil;
}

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

    ((void (*)(id, SEL, ZRect))objc_msgSend)(lb, @selector(setFrame:), ZMakeRect(6, 58, 350, 330));

    if (fo) {
        id f = ((id (*)(id, SEL, double))objc_msgSend)(fo, @selector(systemFontOfSize:), 8.5);
        if (f) ((void (*)(id, SEL, id))objc_msgSend)(lb, @selector(setFont:), f);
    }
    ((void (*)(id, SEL, long))objc_msgSend)(lb, @selector(setNumberOfLines:), 0);

    if (co) {
        id bg = ((id (*)(id, SEL, double, double))objc_msgSend)(co, @selector(colorWithWhite:alpha:), 1.0, 0.80);
        if (bg) ((void (*)(id, SEL, id))objc_msgSend)(lb, @selector(setBackgroundColor:), bg);
        id fg = ((id (*)(id, SEL, double, double))objc_msgSend)(co, @selector(colorWithWhite:alpha:), 0.0, 1.0);
        if (fg) ((void (*)(id, SEL, id))objc_msgSend)(lb, @selector(setTextColor:), fg);
    }

    ((void (*)(id, SEL, BOOL))objc_msgSend)(lb, @selector(setUserInteractionEnabled:), NO);

    NSString *ph = @"=== igpremium v3.23 ===\n[wait] force in 20s";
    ((void (*)(id, SEL, id))objc_msgSend)(lb, @selector(setText:), ph);

    ((void (*)(id, SEL, id))objc_msgSend)(w, @selector(addSubview:), lb);
    if ([w respondsToSelector:@selector(bringSubviewToFront:)])
        ((void (*)(id, SEL, id))objc_msgSend)(w, @selector(bringSubviewToFront:), lb);

    gWin = w;
    gLabel = lb;
    gDirty = 1;
}

static void pushTV(void) {
    if (!gLabel || !gDirty) return;
    gDirty = 0;
    snprintf(gOut, sizeof(gOut), "%s\n· menu ·\n%s", gMBuf, gNBuf);
    gOut[sizeof(gOut) - 1] = 0;
    NSString *s = [NSString stringWithUTF8String:gOut];
    if (!s) return;
    ((void (*)(id, SEL, id))objc_msgSend)(gLabel, @selector(setText:), s);
    if (gWin && [gWin respondsToSelector:@selector(bringSubviewToFront:)])
        ((void (*)(id, SEL, id))objc_msgSend)(gWin, @selector(bringSubviewToFront:), gLabel);
}

// ===================== 安装 =====================
static void installHooks(void) {
    Class ud = NSClassFromString(@"NSUserDefaults");
    if (ud) {
        Method m;
        m = class_getInstanceMethod(ud, @selector(objectForKey:));
        if (m) { orig_obj = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)hook_obj); M("[hook] objectForKey:"); }
        m = class_getInstanceMethod(ud, @selector(integerForKey:));
        if (m) { orig_int = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)hook_int); M("[hook] integerForKey:"); }
        m = class_getInstanceMethod(ud, @selector(boolForKey:));
        if (m) { orig_bool = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)hook_bool); M("[hook] boolForKey:"); }

        m = class_getInstanceMethod(ud, @selector(setObject:forKey:));
        if (m) { orig_setobj = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)hook_setobj); M("[hook] setObject:forKey:"); }
        m = class_getInstanceMethod(ud, @selector(setBool:forKey:));
        if (m) { orig_setbool = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)hook_setbool); M("[hook] setBool:forKey:"); }
        m = class_getInstanceMethod(ud, @selector(setInteger:forKey:));
        if (m) { orig_setint = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)hook_setint); M("[hook] setInteger:forKey:"); }
    }

    Class js = NSClassFromString(@"NSJSONSerialization");
    if (js) {
        Method m = class_getClassMethod(js, @selector(JSONObjectWithData:options:error:));
        if (m) { orig_json = (void *)method_getImplementation(m); method_setImplementation(m, (IMP)hook_json); M("[hook] JSON"); }
    }

    Class ac = NSClassFromString(@"UIAlertController");
    if (ac) {
        SEL s1 = @selector(initWithTitle:message:preferredStyle:);
        Method m1 = class_getInstanceMethod(ac, s1);
        if (m1) { orig_alertInit = (void *)method_getImplementation(m1); method_setImplementation(m1, (IMP)hook_alertInit); M("[hook] alert init"); }

        SEL s2 = NSSelectorFromString(@"+alertControllerWithTitle:message:preferredStyle:");
        (void)s2;
        Method m2 = class_getClassMethod(ac, @selector(initWithTitle:message:preferredStyle:));
        (void)m2;

        // 类方法 hook：走 object_getClass
        Class meta = object_getClass(ac);
        if (meta) {
            Method m3 = class_getInstanceMethod(meta, @selector(alertControllerWithTitle:message:preferredStyle:));
            if (m3) { orig_alertCls = (void *)method_getImplementation(m3); method_setImplementation(m3, (IMP)hook_alertCls); M("[hook] alert cls"); }
        }
    }

    M("[ready] v3.23");
}

static void boot(void) {
    installHooks();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ dumpVipKeys(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ dumpVipKeys(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        gForce = 1;
        M("[!] FORCE MODE ON");
        dumpVipKeys();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(32.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ dumpVipKeys(); });
}

static void heartbeat(void) {
    static int t = 0;
    t++;
    if (!gLabel) attachOverlay();
    pushTV();
    if (t < 900) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ heartbeat(); });
    }
}

__attribute__((constructor)) static void ctor(void) {
    M("[ctor] v3.23 loaded");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ boot(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ heartbeat(); });
}
