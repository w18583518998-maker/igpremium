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

/* 会员相关词 */
static int isVipWord(const char *s) {
    if (!s) return 0;
    if (ciHas(s, "vip")) return 1;
    if (ciHas(s, "tier")) return 1;
    if (ciHas(s, "member")) return 1;
    if (ciHas(s, "premium")) return 1;
    if (ciHas(s, "entitle")) return 1;
    if (ciHas(s, "subscri")) return 1;
    if (ciHas(s, "plan")) return 1;
    if (ciHas(s, "grant")) return 1;
    if (ciHas(s, "pro")) return 1;
    if (isCL(s)) return 1;
    if (ciHas(s, "cheat")) return 1;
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
        if (s && strlen(s) > 60) {
            static char tb[80];
            strncpy(tb, s, 60);
            tb[60] = 0;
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
    char tmp[500];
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

    f.x = 6; f.y = 50; f.w = W - 12; f.h = 240;
    ((void(*)(id, SEL, CDRect))objc_msgSend)(tv, S("setFrame:"), f);

    font = ((id(*)(id, SEL, double))objc_msgSend)(CLS("UIFont"), S("systemFontOfSize:"), 9.5);
    if (font) void1(tv, "setFont:", font);

    white = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
        CLS("UIColor"), S("colorWithRed:green:blue:alpha:"), 1.0, 1.0, 1.0, 1.0);
    black = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
        CLS("UIColor"), S("colorWithRed:0:green:blue:alpha:"), 0.0, 0.0, 0.0, 1.0);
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

/* ---------- UserDefaults 读：命中会员词就强推成会员 ---------- */

static id (*o_obj)(id, SEL, id) = NULL;
static NSInteger (*o_int)(id, SEL, id) = NULL;
static BOOL (*o_bool)(id, SEL, id) = NULL;

static id h_obj(id self, SEL _cmd, id key) {
    id r = o_obj ? o_obj(self, _cmd, key) : nil;
    const char *k = KS(key);
    if (!k || gIn) return r;

    if (isCL(k)) {
        L("[UD] %s = %s -> 999999", k, VS(r));
        return [NSNumber numberWithInt:999999];
    }
    if (isVipWord(k) && !noise(k)) {
        L("[UD] %s = %s", k, VS(r));
        if ([r isKindOfClass:[NSNumber class]]) {
            if (![(NSNumber *)r boolValue]) return [NSNumber numberWithBool:YES];
        } else if ([r isKindOfClass:[NSString class]]) {
            NSString *s = (NSString *)r;
            if ([[s lowercaseString] isEqualToString:@"false"] ||
                [s isEqualToString:@"0"] || [s length] == 0) {
                return @"true";
            }
        } else if (!r) {
            return [NSNumber numberWithBool:YES];
        }
    }
    return r;
}

static NSInteger h_int(id self, SEL _cmd, id key) {
    NSInteger r = o_int ? o_int(self, _cmd, key) : 0;
    const char *k = KS(key);
    if (!k || gIn) return r;

    if (isCL(k)) {
        L("[UD] %s = %ld -> 999999", k, (long)r);
        return 999999;
    }
    if (isVipWord(k) && !noise(k)) {
        L("[UDi] %s = %ld", k, (long)r);
        if (r <= 0) return 1;
    }
    return r;
}

static BOOL h_bool(id self, SEL _cmd, id key) {
    BOOL r = o_bool ? o_bool(self, _cmd, key) : NO;
    const char *k = KS(key);
    if (!k || gIn) return r;

    if (isCL(k)) {
        L("[UD] %s = %d -> YES", k, (int)r);
        return YES;
    }
    if (isVipWord(k) && !noise(k)) {
        L("[UDb] %s = %d -> YES", k, (int)r);
        return YES;
    }
    return r;
}

/* ---------- JSON：预筛 + 打印 + 强改 ---------- */

static id (*o_json)(id, SEL, id, unsigned long, id *) = NULL;

static const char *kNeedle[] = {
    "cheatlimit", "maxcheat", "cheatcount",
    "isvip", "vip", "tier", "member", "premium",
    "entitle", "subscri", "plan", "grant", NULL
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
        NSData *j = [NSJSONSerialization dataWithJSONObject:r options:0 error:NULL];
        if (j) {
            id m = [NSJSONSerialization JSONObjectWithData:j
                                                  options:NSJSONReadingMutableContainers
                                                    error:NULL];
            if (m) {
                int changed = 0;
                int shown = 0;
                NSMutableArray *stack = [NSMutableArray arrayWithObject:m];

                while ([stack count] > 0 && shown < 14) {
                    id cur = [stack lastObject];
                    [stack removeLastObject];

                    if ([cur isKindOfClass:[NSMutableDictionary class]]) {
                        NSMutableDictionary *d = (NSMutableDictionary *)cur;
                        NSArray *ks = [[d allKeys] copy];
                        for (id k in ks) {
                            id v = [d objectForKey:k];
                            const char *kss = KS(k);
                            if (!kss) continue;

                            if (isVipWord(kss) && !noise(kss)) {
                                L("[J] %s = %s", kss, VS(v));
                                shown++;

                                if (isCL(kss)) {
                                    [d setObject:[NSNumber numberWithInt:999999] forKey:k];
                                    changed++;
                                } else if ([v isKindOfClass:[NSNumber class]]) {
                                    const char *t = [(NSNumber *)v objCType];
                                    if (t && (t[0] == 'c' || t[0] == 'B')) {
                                        if (![(NSNumber *)v boolValue]) {
                                            [d setObject:[NSNumber numberWithBool:YES] forKey:k];
                                            changed++;
                                        }
                                    } else if ([(NSNumber *)v integerValue] == 0) {
                                        [d setObject:[NSNumber numberWithInt:1] forKey:k];
                                        changed++;
                                    }
                                } else if ([v isKindOfClass:[NSString class]]) {
                                    NSString *sv = (NSString *)v;
                                    if ([[sv lowercaseString] isEqualToString:@"false"] ||
                                        [sv isEqualToString:@"0"]) {
                                        [d setObject:@"true" forKey:k];
                                        changed++;
                                    } else if ([sv length] == 0) {
                                        [d setObject:@"vip" forKey:k];
                                        changed++;
                                    }
                                }
                            } else if ([v isKindOfClass:[NSMutableDictionary class]] ||
                                       [v isKindOfClass:[NSMutableArray class]]) {
                                [stack addObject:v];
                            }
                        }
                    } else if ([cur isKindOfClass:[NSMutableArray class]]) {
                        for (id v in (NSMutableArray *)cur) {
                            if ([v isKindOfClass:[NSMutableDictionary class]] ||
                                [v isKindOfClass:[NSMutableArray class]]) {
                                [stack addObject:v];
                            }
                        }
                    }
                }

                if (changed) {
                    r = m;
                    L("[J] rewrote %d -> member", changed);
                }
            }
        }
    } @catch (id e) {
        L("[J] err");
    }

    gIn = 0;
    return r;
}

/* ---------- 启动后一次性 dump 会员相关键 ---------- */

static void dumpVipKeys(void) {
    id d;
    NSDictionary *dict;
    NSArray *keys;
    NSUInteger i, n;
    int shown = 0;

    d = call0(CLS("NSUserDefaults"), "standardUserDefaults");
    if (!d) return;
    dict = call0(d, "dictionaryRepresentation");
    if (![dict isKindOfClass:[NSDictionary class]]) return;

    keys = [dict allKeys];
    n = [keys count];
    L("[dump] total keys=%lu", (unsigned long)n);

    for (i = 0; i < n && shown < 12; i++) {
        const char *k = KS([keys objectAtIndex:i]);
        if (!k || strlen(k) > 50) continue;
        if (noise(k)) continue;
        if (!isVipWord(k)) continue;
        L("[K] %s = %s", k, VS([dict objectForKey:[keys objectAtIndex:i]]));
        shown++;
    }
    if (shown == 0) L("[dump] no member key found");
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
    L("=== igpremium v3.17 ===");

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

    dumpVipKeys();
    L("[ready] go tap 4th cheat");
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
