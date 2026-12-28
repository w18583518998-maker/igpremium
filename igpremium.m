#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <unistd.h>
#import <fcntl.h>
#import <string.h>
#import <strings.h>
#import <stdarg.h>
#import <stdlib.h>

static int  gFd = -1;
static int  gDepth = 0;
static __thread int tDepth = 0;

static void L(const char *fmt, ...) {
    if (gFd < 0) return;
    char b[3072];
    va_list ap; va_start(ap, fmt);
    int n = vsnprintf(b, sizeof(b) - 2, fmt, ap);
    va_end(ap);
    if (n <= 0) return;
    if (n > (int)sizeof(b) - 2) n = (int)sizeof(b) - 2;
    b[n++] = '\n';
    write(gFd, b, n);
}

static const char *CS(id o) {
    if (!o) return "(nil)";
    @try {
        if ([o isKindOfClass:[NSString class]]) {
            const char *c = [(NSString *)o UTF8String];
            return c ? c : "(utf8fail)";
        }
        NSString *d = [o description];
        const char *c = d ? [d UTF8String] : NULL;
        return c ? c : "(null)";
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

static BOOL hasBytes(const void *p, size_t n, const char *needle) {
    size_t m = strlen(needle);
    if (!p || n < m) return NO;
    const char *h = (const char *)p;
    for (size_t i = 0; i + m <= n; i++)
        if (h[i] == needle[0] && memcmp(h + i, needle, m) == 0) return YES;
    return NO;
}

/* ---------- UserDefaults ---------- */
static IMP gUD_int = NULL, gUD_bool = NULL, gUD_obj = NULL, gUD_dict = NULL;

static NSInteger hUD_int(id s, SEL c, id k) {
    NSInteger v = ((NSInteger(*)(id, SEL, id))gUD_int)(s, c, k);
    if (!tDepth) {
        tDepth = 1;
        if (susKey(k)) L("[UD-int] %s = %ld", CS(k), (long)v);
        tDepth = 0;
    }
    if (isCL(k)) { if (!tDepth) { tDepth = 1; L("[UD-int] FORCE %s -> 999999", CS(k)); tDepth = 0; } return 999999; }
    return v;
}

static BOOL hUD_bool(id s, SEL c, id k) {
    BOOL v = ((BOOL(*)(id, SEL, id))gUD_bool)(s, c, k);
    if (!tDepth) {
        tDepth = 1;
        if (susKey(k)) L("[UD-bool] %s = %d", CS(k), (int)v);
        tDepth = 0;
    }
    return v;
}

static id hUD_obj(id s, SEL c, id k) {
    id v = ((id(*)(id, SEL, id))gUD_obj)(s, c, k);
    if (!tDepth) {
        tDepth = 1;
        if (susKey(k)) L("[UD-obj] %s = %s", CS(k), CS(v));
        tDepth = 0;
    }
    if (isCL(k) && [v isKindOfClass:[NSNumber class]]) {
        if (!tDepth) { tDepth = 1; L("[UD-obj] FORCE %s -> 999999", CS(k)); tDepth = 0; }
        return [NSNumber numberWithInt:999999];
    }
    return v;
}

static id hUD_dict(id s, SEL c) {
    id d = ((id(*)(id, SEL))gUD_dict)(s, c);
    if (tDepth) return d;
    tDepth = 1;
    @try {
        if ([d isKindOfClass:[NSDictionary class]]) {
            NSArray *ks = [d allKeys];
            L("[UD-DUMP] %lu keys", (unsigned long)[ks count]);
            NSUInteger shown = 0;
            for (id k in ks) {
                if (susKey(k)) { L("   %s = %s", CS(k), CS([d objectForKey:k])); if (++shown > 120) break; }
            }
        }
    } @catch (NSException *e) { L("[UD-DUMP] exc %s", CS([e reason])); }
    tDepth = 0;
    return d;
}

/* ---------- NSDictionary 只读监听 ---------- */
static IMP gDI = NULL, gDM = NULL;

static id hDictI(id s, SEL c, id k) {
    id v = ((id(*)(id, SEL, id))gDI)(s, c, k);
    if (tDepth || !susKey(k)) return v;
    if (isCL(k)) {
        L("[DICT-I] %s = %s   *** CHEATLIMIT ***", CS(k), CS(v));
        if ([v isKindOfClass:[NSNumber class]]) return [NSNumber numberWithInt:999999];
        return v;
    }
    tDepth = 1;
    L("[DICT-I] %s = %s", CS(k), CS(v));
    tDepth = 0;
    return v;
}

static id hDictM(id s, SEL c, id k) {
    id v = ((id(*)(id, SEL, id))gDM)(s, c, k);
    if (tDepth || !susKey(k)) return v;
    tDepth = 1;
    L("[DICT-M] %s = %s", CS(k), CS(v));
    tDepth = 0;
    return v;
}

/* ---------- JSON 解析入口 ---------- */
static IMP gJP = NULL;

static id hJParse(id cls, SEL c, NSData *data, NSInteger opt, NSError **err) {
    @try {
        if (data && [data length] > 0 && [data length] < 400000) {
            const void *p = [data bytes];
            size_t n = (size_t)[data length];
            if (hasBytes(p, n, "cheat") || hasBytes(p, n, "Cheat") ||
                hasBytes(p, n, "vip")   || hasBytes(p, n, "ViP")) {
                NSString *str = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                if (!str) str = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
                if (str) {
                    NSUInteger len = [str length];
                    NSString *cut = [str substringToIndex:MIN(len, (NSUInteger)900)];
                    L("[JSON] %s", CS(cut));
                }
            }
        }
    } @catch (NSException *e) {}
    return ((id(*)(id, SEL, NSData *, NSInteger, NSError **))gJP)(cls, c, data, opt, err);
}

/* ---------- 安装 ---------- */
static void hookCls(Class c, SEL s, IMP n, IMP *o) {
    if (!c || !s) return;
    Method m = class_getInstanceMethod(c, s);
    if (!m) { L("[hook] miss %s %s", class_getName(c), sel_getName(s)); return; }
    IMP cur = method_getImplementation(m);
    if (cur == n) return;
    if (o && !*o) *o = cur;
    method_setImplementation(m, n);
    L("[hook] ok %s %s", class_getName(c), sel_getName(s));
}

static void installAll(void) {
    Class ud = [NSUserDefaults class];
    hookCls(ud, @selector(integerForKey:), (IMP)hUD_int, &gUD_int);
    hookCls(ud, @selector(boolForKey:), (IMP)hUD_bool, &gUD_bool);
    hookCls(ud, @selector(objectForKey:), (IMP)hUD_obj, &gUD_obj);
    hookCls(ud, @selector(dictionaryRepresentation), (IMP)hUD_dict, &gUD_dict);

    Class ci = NSClassFromString(@"__NSDictionaryI");
    Class cm = NSClassFromString(@"__NSDictionaryM");
    Class cb = NSClassFromString(@"NSDictionary");
    if (cb) hookCls(object_getClass(cb), @selector(dictionaryWithObjects:forKeys:count:), NULL, NULL);
    if (ci) hookCls(ci, @selector(objectForKey:), (IMP)hDictI, &gDI);
    if (cm) hookCls(cm, @selector(objectForKey:), (IMP)hDictM, &gDM);

    Class js = NSClassFromString(@"NSJSONSerialization");
    if (js) hookCls(object_getClass(js), @selector(JSONObjectWithData:options:error:), (IMP)hJParse, &gJP);
}

__attribute__((constructor))
static void init_dylib(void) {
    const char *home = getenv("HOME");
    char p[1024];
    if (home) snprintf(p, sizeof(p), "%s/Documents/igpremium_dump.txt", home);
    else snprintf(p, sizeof(p), "/tmp/igpremium_dump.txt");
    gFd = open(p, O_WRONLY | O_CREAT | O_APPEND, 0644);
    L("===== igpremium v3.8 start =====");
    installAll();
    for (int i = 1; i <= 6; i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((4.0 * i) * NSEC_PER_SEC)),
                       dispatch_get_global_queue(0, 0), ^{
            if (tDepth) return;
            tDepth = 1;
            @try { [[NSUserDefaults standardUserDefaults] dictionaryRepresentation]; }
            @catch (NSException *e) {}
            tDepth = 0;
        });
    }
}
