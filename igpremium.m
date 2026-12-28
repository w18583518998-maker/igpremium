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
static __thread int tDepth = 0;
static volatile int gDirty = 0;
static int gTicks = 0;

static SEL S(const char *n) { return sel_registerName(n); }
static id CLS(const char *n) { return (id)objc_getClass(n); }

static id call0(id o, const char *s) {
    if (!o) return nil;
    return ((id(*)(id, SEL))objc_msgSend)(o, S(s));
}
static id call1(id o, const char *s, id a) {
    if (!o) return nil;
    return ((id(*)(id, SEL, id))objc_msgSend)(o, S(s), a);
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

/* 只认 cheat 相关的键，其余全当噪声丢掉 */
static int susKey(const char *s) {
    size_t n;
    if (!s) return 0;
    n = strlen(s);
    if (n < 4 || n > 90) return 0;
    if (ciHas(s, "cheat")) return 1;
    if (ciHas(s, "vip")) return 1;
    return 0;
}

static const char *CS(id o) {
    const char *r = "(?)";
    if (!o) return "(nil)";
    if (tDepth > 6) return "(deep)";
    tDepth++;
    if ([o isKindOfClass:[NSString class]]) {
        r = [(NSString *)o UTF8String];
    } else {
        id d = call0(o, "description");
        if ([d isKindOfClass:[NSString class]]) r = [(NSString *)d UTF8String];
    }
    tDepth--;
    return r ? r : "(null)";
}

static CDRect getBounds(id v) {
    CDRect r = { 0, 0, 375, 812 };
    if (!v) return r;
    r = ((CDRect(*)(id, SEL))objc_msgSend)(v, S("bounds"));
    return r;
}

static void L(const char *fmt, ...) {
    char tmp[1024];
    va_list ap;
    size_t n;
    size_t keep;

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

    f.x = 6; f.y = 50; f.w = W - 12; f.h = 150;
    ((void(*)(id, SEL, CDRect))objc_msgSend)(tv, S("setFrame:"), f);

    font = ((id(*)(id, SEL, double))objc_msgSend)(CLS("UIFont"), S("systemFontOfSize:"), 9.5);
    if (font) void1(tv, "setFont:", font);

    white = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
        CLS("UIColor"), S("colorWithRed:green:blue:alpha:"), 1.0, 1.0, 1.0, 1.0);
    black = ((id(*)(id, SEL, double, double, double, double))objc_msgSend)(
        CLS("UIColor"), S("colorWithRed:green:blue:alpha:"), 0.0, 0.0, 0.0, 1.0);
    if (white) void1(tv, "setBackgroundColor:", white);
    if (black) void1(tv, "setTextColor:", black);

    /* 触摸硬穿透，不挡游戏任何点击 */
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
    st = gBufLen > 1400 ? gBufLen - 1400 : 0;
    s = ((id(*)(id, SEL, const char *))objc_msgSend)(CLS("NSString"),
        S("stringWithUTF8String:"), gBuf + st);
    if (s) void1(gTV, "setText:", s);
}

static void scanUD(void) {
    id d, dict;
    NSArray *keys;
    NSUInteger i, cnt;

    d = call0(CLS("NSUserDefaults"), "standardUserDefaults");
    if (!d) return;
    dict = call0(d, "dictionaryRepresentation");
    if (!dict) return;
    keys = [(NSDictionary *)dict allKeys];
    if (!keys) return;
    cnt = [keys count];
    if (cnt > 900) return;

    for (i = 0; i < cnt; i++) {
        id k = [keys objectAtIndex:i];
        const char *ks = CS(k);
        if (isCL(ks) || susKey(ks)) {
            L("[UDSET] %s = %s", ks, CS([(NSDictionary *)dict objectForKey:k]));
        }
    }
}

static id (*o_ud_int)(id, SEL, id) = NULL;
static id (*o_ud_obj)(id, SEL, id) = NULL;
static BOOL (*o_ud_bool)(id, SEL, id) = NULL;
static id (*o_dict_obj)(id, SEL, id) = NULL;
static void (*o_set_obj)(id, SEL, id, id) = NULL;
static id (*o_json)(id, SEL, id, unsigned long, id *) = NULL;

static id hook_ud_int(id self, SEL _cmd, id key) {
    id r = o_ud_int ? o_ud_int(self, _cmd, key) : nil;
    const char *k = CS(key);
    if (isCL(k)) {
        L("[UDi] %s = %s -> 999999", k, CS(r));
        return [NSNumber numberWithInt:999999];
    }
    return r;
}

static BOOL hook_ud_bool(id self, SEL _cmd, id key) {
    BOOL r = o_ud_bool ? o_ud_bool(self, _cmd, key) : NO;
    const char *k = CS(key);
    if (isCL(k)) {
        L("[UDb] %s = %d -> YES", k, (int)r);
        return YES;
    }
    return r;
}

static id hook_ud_obj(id self, SEL _cmd, id key) {
    id r = o_ud_obj ? o_ud_obj(self, _cmd, key) : nil;
    const char *k = CS(key);
    if (isCL(k)) {
        L("[UDo] %s = %s -> 999999", k, CS(r));
        return [NSNumber numberWithInt:999999];
    }
    return r;
}

static id hook_dict_obj(id self, SEL _cmd, id key) {
    id r = o_dict_obj ? o_dict_obj(self, _cmd, key) : nil;
    const char *k = CS(key);
    if (isCL(k)) {
        L("[DI] %s = %s -> 999999", k, CS(r));
        return [NSNumber numberWithInt:999999];
    }
    return r;
}

static void hook_set_obj(id self, SEL _cmd, id obj, id key) {
    const char *k = CS(key);
    if (isCL(k)) L("[DSET] %s = %s", k, CS(obj));
    if (o_set_obj) o_set_obj(self, _cmd, obj, key);
}

static id hook_json(id self, SEL _cmd, id data, unsigned long opt, id *err) {
    id r = o_json ? o_json(self, _cmd, data, opt, err) : nil;
    const char *ds;
    if (r) {
        ds = CS(r);
        if (ds && (ciHas(ds, "cheatlimit") || ciHas(ds, "entitle") || ciHas(ds, "vip"))) {
            char tmp[700];
            strncpy(tmp, ds, sizeof(tmp) - 1);
            tmp[sizeof(tmp) - 1] = 0;
            L("[JSON] %s", tmp);
        }
    }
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
    Class ud  = objc_getClass("NSUserDefaults");
    Class dic = objc_getClass("NSDictionary");
    Class mdc = objc_getClass("NSMutableDictionary");
    Class js  = objc_getClass("NSJSONSerialization");

    buildOverlay();
    L("=== igpremium v3.12 ===");

    if (ud) {
        hookIns(ud, "integerForKey:", (IMP)hook_ud_int, (IMP *)&o_ud_int);
        hookIns(ud, "boolForKey:", (IMP)hook_ud_bool, (IMP *)&o_ud_bool);
        hookIns(ud, "objectForKey:", (IMP)hook_ud_obj, (IMP *)&o_ud_obj);
        L("[hook] UserDefaults ok");
    }
    if (dic) {
        hookIns(dic, "objectForKey:", (IMP)hook_dict_obj, (IMP *)&o_dict_obj);
        L("[hook] NSDictionary ok");
    }
    if (mdc) {
        hookIns(mdc, "setObject:forKey:", (IMP)hook_set_obj, (IMP *)&o_set_obj);
        L("[hook] NSMutableDictionary ok");
    }
    if (js) {
        hookCls(js, "JSONObjectWithData:options:error:", (IMP)hook_json, (IMP *)&o_json);
        L("[hook] JSON ok");
    }

    scanUD();
    L("[ready] now open 4th cheat");
}

static void loopTick(void) {
    gTicks++;
    buildOverlay();
    scanUD();
    gDirty = 1;
    refreshOverlay();
    if (gTicks < 30) {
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
