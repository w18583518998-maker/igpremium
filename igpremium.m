#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <unistd.h>
#import <fcntl.h>
#import <string.h>
#import <strings.h>
#import <stdarg.h>
#import <stdlib.h>

typedef struct { double x, y, w, h; } IGPRect;

static int  gFd = -1;
static __thread int tDepth = 0;
static char gBuf[24000];
static size_t gBufLen = 0;
static id   gTV = nil;

static void L(const char *fmt, ...) {
    char b[1400];
    va_list ap; va_start(ap, fmt);
    int n = vsnprintf(b, sizeof(b) - 2, fmt, ap);
    va_end(ap);
    if (n <= 0) return;
    if (n > (int)sizeof(b) - 2) n = (int)sizeof(b) - 2;
    b[n++] = '\n';
    if (gFd >= 0) write(gFd, b, n);
    if (gBufLen + (size_t)n + 1 < sizeof(gBuf)) {
        memcpy(gBuf + gBufLen, b, (size_t)n);
        gBufLen += (size_t)n;
        gBuf[gBufLen] = 0;
    }
}

static const char *CS(id o) {
    if (!o) return "(nil)";
    @try {
        if ([o isKindOfClass:[NSString class]]) {
            const char *c = [(NSString *)o UTF8String];
            return c ? c : "(utf8)";
        }
        NSString *d = [o description];
        const char *c = d ? [d UTF8String] : NULL;
        return c ? c : "(?)";
    } @catch (NSException *e) { return "(exc)"; }
}

static BOOL susKey(id k) {
    if (!k) return NO;
    @try {
        if (![k isKindOfClass:[NSString class]]) return NO;
        const char *c = [(NSString *)k UTF8String];
        if (!c) return NO;
        size_t n = strlen(c);
        if (n < 4 || n > 90) return NO;
        if (strncasecmp(c, "cheat", 5) == 0)   return YES;
        if (strncasecmp(c, "vip", 3) == 0)     return YES;
        if (strncasecmp(c, "entitle", 7) == 0) return YES;
        if (strcasestr(c, "limit"))    return YES;
        if (strcasestr(c, "premium"))  return YES;
        if (strcasestr(c, "unlock"))   return YES;
        if (strcasestr(c, "subscri"))  return YES;
        if (strcasestr(c, "purchase")) return YES;
        if (strcasestr(c, "authoriz")) return YES;
        return NO;
    } @catch (NSException *e) { return NO; }
}

static BOOL isCL(id k) {
    if (!k) return NO;
    @try {
        if (![k isKindOfClass:[NSString class]]) return NO;
        const char *c = [(NSString *)k UTF8String];
        if (!c) return NO;
        size_t n = strlen(c);
        if (n < 10) return NO;
        for (size_t i = 0; i + 10 <= n; i++)
            if (strncasecmp(c + i, "cheatlimit", 10) == 0) return YES;
        return NO;
    } @catch (NSException *e) { return NO; }
}

static BOOL hasBytes(const void *p, size_t n, const char *nd) {
    size_t m = strlen(nd);
    if (!p || n < m) return NO;
    const char *h = (const char *)p;
    for (size_t i = 0; i + m <= n; i++)
        if (h[i] == nd[0] && memcmp(h + i, nd, m) == 0) return YES;
    return NO;
}

/* ---------- UserDefaults ---------- */
static IMP gUDi = NULL, gUDb = NULL, gUDo = NULL, gUDd = NULL;

static NSInteger hUDi(id s, SEL c, id k) {
    NSInteger v = ((NSInteger(*)(id, SEL, id))gUDi)(s, c, k);
    if (susKey(k) && !tDepth) { tDepth = 1; L("[UDi] %s = %ld", CS(k), (long)v); tDepth = 0; }
    if (isCL(k)) { if (!tDepth) { tDepth = 1; L("[UDi] FORCE %s -> 999999", CS(k)); tDepth = 0; } return 999999; }
    return v;
}
static BOOL hUDb(id s, SEL c, id k) {
    BOOL v = ((BOOL(*)(id, SEL, id))gUDb)(s, c, k);
    if (susKey(k) && !tDepth) { tDepth = 1; L("[UDb] %s = %d", CS(k), (int)v); tDepth = 0; }
    return v;
}
static id hUDo(id s, SEL c, id k) {
    id v = ((id(*)(id, SEL, id))gUDo)(s, c, k);
    if (susKey(k) && !tDepth) { tDepth = 1; L("[UDo] %s = %s", CS(k), CS(v)); tDepth = 0; }
    if (isCL(k) && [v isKindOfClass:[NSNumber class]]) {
        if (!tDepth) { tDepth = 1; L("[UDo] FORCE %s -> 999999", CS(k)); tDepth = 0; }
        return [NSNumber numberWithInt:999999];
    }
    return v;
}
static id hUDd(id s, SEL c) {
    id d = ((id(*)(id, SEL))gUDd)(s, c);
    if (tDepth || ![d isKindOfClass:[NSDictionary class]]) return d;
    tDepth = 1;
    @try {
        NSArray *ks = [d allKeys];
        L("[UDSET] %lu keys", (unsigned long)[ks count]);
        NSUInteger shown = 0;
        for (id k in ks) {
            if (susKey(k)) { L("  %s = %s", CS(k), CS([d objectForKey:k])); if (++shown > 100) break; }
        }
    } @catch (NSException *e) { L("[UDSET] exc %s", CS([e reason])); }
    tDepth = 0;
    return d;
}

/* ---------- NSDictionary ---------- */
static IMP gDI = NULL, gDM = NULL;

static id hDI(id s, SEL c, id k) {
    id v = ((id(*)(id, SEL, id))gDI)(s, c, k);
    if (tDepth || !susKey(k)) return v;
    if (isCL(k)) {
        L("[DI] %s = %s   *** CHEATLIMIT ***", CS(k), CS(v));
        if ([v isKindOfClass:[NSNumber class]]) return [NSNumber numberWithInt:999999];
        return v;
    }
    tDepth = 1;
    L("[DI] %s = %s", CS(k), CS(v));
    tDepth = 0;
    return v;
}
static id hDM(id s, SEL c, id k) {
    id v = ((id(*)(id, SEL, id))gDM)(s, c, k);
    if (tDepth || !susKey(k)) return v;
    tDepth = 1;
    L("[DM] %s = %s", CS(k), CS(v));
    tDepth = 0;
    return v;
}

/* ---------- JSON ---------- */
static IMP gJP = NULL;
static id hJP(id cls, SEL c, NSData *data, NSInteger opt, NSError **err) {
    @try {
        if (data && [data length] > 2 && [data length] < 400000) {
            const void *p = [data bytes];
            size_t n = (size_t)[data length];
            if (hasBytes(p, n, "cheat") || hasBytes(p, n, "Cheat") ||
                hasBytes(p, n, "vip")   || hasBytes(p, n, "ViP")) {
                NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                if (!s) s = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
                if (s) {
                    NSString *cut = [s substringToIndex:MIN([s length], (NSUInteger)800)];
                    L("[JSON] %s", CS(cut));
                }
            }
        }
    } @catch (NSException *e) {}
    return ((id(*)(id, SEL, NSData *, NSInteger, NSError **))gJP)(cls, c, data, opt, err);
}

/* ---------- 界面覆盖层 ---------- */
static void showOverlay(void) {
    @try {
        if (!gBufLen) { L("[overlay] no data yet"); return; }
        Class appC = NSClassFromString(@"UIApplication");
        Class tvC  = NSClassFromString(@"UITextView");
        if (!appC || !tvC) return;
        id app = ((id(*)(id, SEL))objc_msgSend)((id)appC, sel_registerName("sharedApplication"));
        id win = nil;
        id wins = ((id(*)(id, SEL))objc_msgSend)(app, sel_registerName("windows"));
        if ([wins isKindOfClass:[NSArray class]] && [(NSArray *)wins count])
            win = [(NSArray *)wins objectAtIndex:0];
        if (!win) return;
        if (!gTV) {
            IGPRect r = {10.0, 46.0, 355.0, 600.0};
            id tv = ((id(*)(id, SEL, IGPRect))objc_msgSend)(
                        ((id(*)(id, SEL))objc_msgSend)((id)tvC, sel_registerName("alloc")),
                        sel_registerName("initWithFrame:"), r);
            if (!tv) return;
            ((void(*)(id, SEL, BOOL))objc_msgSend)(tv, sel_registerName("setEditable:"), NO);
            ((void(*)(id, SEL, BOOL))objc_msgSend)(tv, sel_registerName("setScrollEnabled:"), YES);
            gTV = tv;
            ((void(*)(id, SEL, id))objc_msgSend)(win, sel_registerName("addSubview:"), gTV);
        }
        NSString *t = [NSString stringWithUTF8String:gBuf];
        ((void(*)(id, SEL, id))objc_msgSend)(gTV, sel_registerName("setText:"), t ?: @"");
        L("[overlay] updated %lu bytes", (unsigned long)gBufLen);
    } @catch (NSException *e) {}
}

/* ---------- 安装 ---------- */
static void hookCls(Class c, SEL s, IMP n, IMP *o) {
    if (!c || !s) return;
    Method m = class_getInstanceMethod(c, s);
    if (!m) return;
    IMP cur = method_getImplementation(m);
    if (cur == n) return;
    if (o && !*o) *o = cur;
    method_setImplementation(m, n);
    L("[hook] %s %s", class_getName(c), sel_getName(s));
}

static void installAll(void) {
    Class ud = [NSUserDefaults class];
    hookCls(ud, @selector(integerForKey:), (IMP)hUDi, &gUDi);
    hookCls(ud, @selector(boolForKey:),    (IMP)hUDb, &gUDb);
    hookCls(ud, @selector(objectForKey:),  (IMP)hUDo, &gUDo);
    hookCls(ud, @selector(dictionaryRepresentation), (IMP)hUDd, &gUDd);

    Class ci = NSClassFromString(@"__NSDictionaryI");
    Class cm = NSClassFromString(@"__NSDictionaryM");
    if (ci) hookCls(ci, @selector(objectForKey:), (IMP)hDI, &gDI);
    if (cm) hookCls(cm, @selector(objectForKey:), (IMP)hDM, &gDM);

    Class js = NSClassFromString(@"NSJSONSerialization");
    if (js) hookCls(object_getClass(js), @selector(JSONObjectWithData:options:error:), (IMP)hJP, &gJP);

    L("[install] done");
}

__attribute__((constructor))
static void init_dylib(void) {
    const char *home = getenv("HOME");
    if (home) {
        char p[1024];
        snprintf(p, sizeof(p), "%s/Documents/igpremium_dump.txt", home);
        gFd = open(p, O_WRONLY | O_CREAT | O_APPEND, 0644);
    }
    L("===== igpremium v3.9 (on-screen) =====");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        installAll();
    });
    for (int i = 1; i <= 12; i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((6.0 * i) * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            @autoreleasepool {
                if (!tDepth) {
                    tDepth = 1;
                    @try { [[NSUserDefaults standardUserDefaults] dictionaryRepresentation]; }
                    @catch (NSException *e) {}
                    tDepth = 0;
                }
                showOverlay();
            }
        });
    }
}
