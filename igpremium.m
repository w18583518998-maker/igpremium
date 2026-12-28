// igpremium.m  v3.3  —  词表收紧 + 全键观察 + 强化宽扫
// 不要 #import <UIKit/UIKit.h>

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <objc/message.h>
#import <signal.h>
#import <unistd.h>
#import <fcntl.h>
#import <string.h>
#import <ctype.h>

// ===== 开关 =====
#define ENABLE_JSON_HOOK     1
#define ENABLE_PREFS_HOOK    1
#define ENABLE_METHOD_SWEEP  1
#define ENABLE_WIDE_DUMP     1
#define ENABLE_KEY_WATCH     1   // 全键观察：所有读写过的键名都写日志

#define JSON_MAX_BYTES   (8u * 1024u * 1024u)
#define FIX_MAX_DEPTH    20
#define FIX_MAX_NODES    100000L
#define LOG_CAP_BYTES    (6u * 1024u * 1024u)
#define WIDE_CAP         30000
#define KEY_CAP          800

static int          gFd      = -1;
static volatile int gReady   = 0;
static long         gFixes   = 0;
static int          gSweeps  = 0;
static long         gWide    = 0;
static NSString    *gPrefix  = nil;
static NSMutableSet *gDone   = nil;
static NSMutableSet *gKeySeen = nil;

// ---------- 崩溃安全日志 ----------
static void L(const char *fmt, ...) {
    if (gFd < 0) return;
    char b[1000];
    va_list ap; va_start(ap, fmt);
    int n = vsnprintf(b, sizeof(b) - 2, fmt, ap);
    va_end(ap);
    if (n <= 0) return;
    if (n > 998) n = 998;
    b[n++] = '\n';
    ssize_t r = write(gFd, b, (size_t)n);
    (void)r;
}

static void logOpen(void) {
    if (gFd >= 0) return;
    NSArray *d = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    if (d.count == 0) return;
    NSString *p = [d[0] stringByAppendingPathComponent:@"igpremium_dump.txt"];
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:p]) {
        NSDictionary *a = [fm attributesOfItemAtPath:p error:nil];
        if (a && [a fileSize] > LOG_CAP_BYTES) [fm removeItemAtPath:p error:nil];
    }
    gFd = open(p.UTF8String, O_WRONLY | O_CREAT | O_APPEND, 0644);
    L("=== igpremium v3.3 start pid=%d ===", getpid());
}

// ---------- 大小写无关子串 ----------
static BOOL containsCI(const char *hay, const char *needle) {
    if (!hay || !needle || !*needle) return NO;
    size_t nl = strlen(needle);
    for (const char *p = hay; *p; p++) {
        size_t i = 0;
        while (i < nl && p[i] &&
               tolower((unsigned char)p[i]) == tolower((unsigned char)needle[i])) i++;
        if (i == nl) return YES;
    }
    return NO;
}

// ---------- 异常兜底 ----------
static NSUncaughtExceptionHandler *gPrevHandler = NULL;

static void onException(NSException *e) {
    L("=== UNCAUGHT EXCEPTION name=%s reason=%s ===",
      e.name.UTF8String ?: "?", e.reason.UTF8String ?: "?");
    for (NSString *s in e.callStackSymbols) L("  %s", s.UTF8String);
    if (gPrevHandler) gPrevHandler(e);
}

static void onSignal(int sig) {
    L("=== SIGNAL %d ===", sig);
    signal(sig, SIG_DFL);
    raise(sig);
}

static void installHandlers(void) {
    gPrevHandler = NSGetUncaughtExceptionHandler();
    NSSetUncaughtExceptionHandler(&onException);
    signal(SIGSEGV, onSignal);
    signal(SIGABRT, onSignal);
    signal(SIGBUS,  onSignal);
    signal(SIGILL,  onSignal);
}

// ---------- 只认主包内类 ----------
static BOOL classInApp(Class c) {
    if (!c) return NO;
    if (!gPrefix) {
        NSString *b = [[NSBundle mainBundle] bundlePath];
        gPrefix = b.length ? [b copy] : @"";
    }
    if (gPrefix.length == 0) return YES;
    const char *img = class_getImageName(c);
    if (!img) return NO;
    return strncmp(img, gPrefix.UTF8String, gPrefix.length) == 0;
}

// ---------- 容器修复 ----------
static id fixRec(id o, int depth, long *budget) {
    if (!o || *budget <= 0 || depth > FIX_MAX_DEPTH) return o;
    if ([o isKindOfClass:[NSDictionary class]]) {
        NSDictionary *src = (NSDictionary *)o;
        if ((long)src.count > *budget) return o;
        NSMutableDictionary *dst = [NSMutableDictionary dictionaryWithCapacity:src.count];
        for (id k in src) {
            (*budget)--;
            id v = fixRec([src objectForKey:k], depth + 1, budget);
            if (k && v) dst[k] = v;
        }
        gFixes += (long)src.count;
        return dst;
    }
    if ([o isKindOfClass:[NSArray class]]) {
        NSArray *src = (NSArray *)o;
        if ((long)src.count > *budget) return o;
        NSMutableArray *dst = [NSMutableArray arrayWithCapacity:src.count];
        for (id v in src) {
            (*budget)--;
            id f = fixRec(v, depth + 1, budget);
            [dst addObject:(f ?: [NSNull null])];
        }
        gFixes += (long)src.count;
        return dst;
    }
    return o;
}

static id fixTop(id o, const char *who) {
    if (!o) return o;
    if (![o isKindOfClass:[NSDictionary class]] && ![o isKindOfClass:[NSArray class]]) return o;
    long budget = FIX_MAX_NODES;
    @try {
        id r = fixRec(o, 0, &budget);
        L("[fix] %s budget_left=%ld", who, budget);
        return r;
    } @catch (NSException *e) {
        L("[fix] EXC %s %s", who, e.name.UTF8String ?: "?");
        return o;
    }
}

// ---------- JSON hook ----------
#if ENABLE_JSON_HOOK
static id (*orig_jsonData)(id, SEL, NSData *, NSJSONReadingOptions, NSError **) = NULL;
static id (*orig_jsonStream)(id, SEL, NSInputStream *, NSJSONReadingOptions, NSError **) = NULL;

static id hook_jsonData(id self, SEL _cmd, NSData *data, NSJSONReadingOptions opt, NSError **err) {
    if (!gReady || !data || data.length == 0 || data.length > JSON_MAX_BYTES)
        return orig_jsonData(self, _cmd, data, opt, err);
    @try {
        id r = orig_jsonData(self, _cmd, data, (opt | NSJSONReadingMutableContainers), err);
        return fixTop(r, "jsonData");
    } @catch (NSException *e) {
        L("[json] EXC %s", e.name.UTF8String ?: "?");
        return orig_jsonData(self, _cmd, data, opt, err);
    }
}

static id hook_jsonStream(id self, SEL _cmd, NSInputStream *st, NSJSONReadingOptions opt, NSError **err) {
    if (!gReady) return orig_jsonStream(self, _cmd, st, opt, err);
    @try {
        id r = orig_jsonStream(self, _cmd, st, (opt | NSJSONReadingMutableContainers), err);
        return fixTop(r, "jsonStream");
    } @catch (NSException *e) {
        L("[json] EXC stream %s", e.name.UTF8String ?: "?");
        return orig_jsonStream(self, _cmd, st, opt, err);
    }
}
#endif

// ---------- 键名判定（v3.3 收紧） ----------
// 强词：substring 安全，不会污染系统键
static const char *kStrongWords[] = {
    "premium", "purchase", "subscri", "entitle", "unlock",
    "membership", "vip", "ispro", "is_pro", "proversion",
    "paiduser", "fullversion", "adfree", "noads", "removeads",
    "donat", "patron", "lifetime", "unlimited", "isfull", NULL
};
// 危险短词已删：pro / paid / owned / activate（v3.1 的污染源）

static BOOL keyIsPremium(NSString *k) {
    if (![k isKindOfClass:[NSString class]] || k.length == 0) return NO;
    const char *s = k.UTF8String;
    for (int i = 0; kStrongWords[i]; i++)
        if (containsCI(s, kStrongWords[i])) return YES;
    return NO;
}

static BOOL keyIsSlot(NSString *k) {
    if (![k isKindOfClass:[NSString class]] || k.length == 0) return NO;
    const char *s = k.UTF8String;
    static const char *w[] = {"slot","maxfeature","featurecount","activecount",
                              "activemod","maxmod","modcount","selectedcount",
                              "limit","allowed","quota","maxselect","maxcount",
                              "enabledcount","selected","capacity", NULL};
    for (int i = 0; w[i]; i++) if (containsCI(s, w[i])) return YES;
    return NO;
}

// iOSGods / 菜单作者前缀：gamestoty 是当前这个包的
static BOOL keyIsMenuOwned(NSString *k) {
    if (![k isKindOfClass:[NSString class]] || k.length == 0) return NO;
    const char *s = k.UTF8String;
    static const char *w[] = {"gamestoty","iosgods","ig_","igmenu","modmenu",
                              "hack","cheat","tweak","substrate", NULL};
    for (int i = 0; w[i]; i++) if (containsCI(s, w[i])) return YES;
    return NO;
}

#if ENABLE_KEY_WATCH
static void noteKey(NSString *k, const char *op) {
    if (!k || ![k isKindOfClass:[NSString class]] || k.length == 0) return;
    if (!gKeySeen) gKeySeen = [NSMutableSet set];
    @synchronized (gKeySeen) {
        if (gKeySeen.count >= KEY_CAP) return;
        if ([gKeySeen containsObject:k]) return;
        [gKeySeen addObject:k];
    }
    L("[key] %s %s", op, k.UTF8String);
}
#endif

// ---------- NSUserDefaults hook ----------
#if ENABLE_PREFS_HOOK
static id       (*orig_objForKey)    (id, SEL, NSString *) = NULL;
static BOOL     (*orig_boolForKey)   (id, SEL, NSString *) = NULL;
static NSInteger(*orig_intForKey)    (id, SEL, NSString *) = NULL;
static void     (*orig_setObject)    (id, SEL, id, NSString *) = NULL;
static void     (*orig_setBool)      (id, SEL, BOOL, NSString *) = NULL;
static void     (*orig_setInteger)   (id, SEL, NSInteger, NSString *) = NULL;

static id hook_objForKey(id self, SEL _cmd, NSString *k) {
    id v = orig_objForKey(self, _cmd, k);
    if (!gReady) return v;
#if ENABLE_KEY_WATCH
    noteKey(k, "get");
#endif
    if (keyIsPremium(k)) {
        L("[prefs] objForKey %s -> premium", k.UTF8String);
        if ([v isKindOfClass:[NSNumber class]]) return @YES;
        if (!v) return @"premium";
        return v;
    }
    if (keyIsSlot(k)) {
        L("[prefs] objForKey %s (slot) -> 999", k.UTF8String);
        return @999;
    }
    return v;
}

static BOOL hook_boolForKey(id self, SEL _cmd, NSString *k) {
    BOOL v = orig_boolForKey(self, _cmd, k);
    if (!gReady) return v;
#if ENABLE_KEY_WATCH
    noteKey(k, "bool");
#endif
    if (keyIsPremium(k)) {
        L("[prefs] boolForKey %s %d -> 1", k.UTF8String, (int)v);
        return YES;
    }
    return v;
}

static NSInteger hook_intForKey(id self, SEL _cmd, NSString *k) {
    NSInteger v = orig_intForKey(self, _cmd, k);
    if (!gReady) return v;
#if ENABLE_KEY_WATCH
    noteKey(k, "int");
#endif
    if (keyIsSlot(k)) {
        L("[prefs] integerForKey %s %ld (slot) -> 999", k.UTF8String, (long)v);
        return 999;
    }
    return v;
}

static void hook_setObject(id self, SEL _cmd, id val, NSString *k) {
#if ENABLE_KEY_WATCH
    if (gReady) noteKey(k, "set");
#endif
    if (gReady && keyIsMenuOwned(k)) {
        L("[prefs] setObject %s = %s", k.UTF8String,
          [[val description] UTF8String] ?: "nil");
    }
    orig_setObject(self, _cmd, val, k);
}

static void hook_setBool(id self, SEL _cmd, BOOL val, NSString *k) {
    if (gReady && keyIsPremium(k) && !val) {
        L("[prefs] block setBool NO %s", k.UTF8String);
        return;
    }
    orig_setBool(self, _cmd, val, k);
}

static void hook_setInteger(id self, SEL _cmd, NSInteger val, NSString *k) {
    if (gReady && keyIsSlot(k)) {
        L("[prefs] block setInteger %ld %s", (long)val, k.UTF8String);
        return;
    }
    orig_setInteger(self, _cmd, val, k);
}
#endif

// ---------- 词表 ----------
static BOOL hasWord(const char *name, const char **words) {
    if (!name) return NO;
    for (int i = 0; words[i]; i++) if (containsCI(name, words[i])) return YES;
    return NO;
}

static const char *kMethodWords[] = {"premium","isPro","isVip","purchase","subscri",
                                     "entitle","unlock","paiduser","lifetime",
                                     "isMember","unlimited", NULL};
static const char *kLimitWords[]  = {"limit","max","remaining","quota","capacity",
                                     "slot","maxFeature","maxMod","allowed",
                                     "maxCount","enableCount", NULL};
static const char *kBlockedWords[]= {"reached","shouldLock","isLocked","blocked",
                                     "isExhausted","canUse","denied",
                                     "canEnable","canSelect","canActivate",
                                     "isAtLimit","needsUpgrade","requirePremium", NULL};
static const char *kClassWords[]  = {"Premium","Purchase","IAP","Store","Billing",
                                     "Account","Member","Subscription", NULL};
static const char *kMenuWords[]   = {"Menu","Mod","Toggle","Switch","Feature","Cheat",
                                     "Option","Hack","Slider","Tab","Panel","Overlay",
                                     "Window","Debug","Admin","Pro","Vip","Premium",
                                     "Setting","Config","Pref","Manager","Helper",
                                     "Enable","Limit","Purchase","IAP", NULL};

#if ENABLE_METHOD_SWEEP
static void hookHit(Class cls, Method m) {
    if (!m) return;
    if (method_getNumberOfArguments(m) != 2) return;
    const char *name = sel_getName(method_getName(m));
    const char *enc  = method_getTypeEncoding(m);
    if (!enc || !enc[0]) return;

    BOOL isBlocked = hasWord(name, kBlockedWords);
    BOOL isMethod  = hasWord(name, kMethodWords);
    BOOL isLimit   = hasWord(name, kLimitWords);
    if (!isBlocked && !isMethod && !isLimit) return;

    char r = enc[0];
    IMP old = method_getImplementation(m);
    __block IMP o = old;

    if (r == 'B' || r == 'c' || r == 'C') {
        BOOL give = isBlocked ? NO : YES;
        IMP nw = imp_implementationWithBlock(^BOOL(id s, SEL c) {
            @try { return give; } @catch (NSException *e) {
                return ((BOOL(*)(id, SEL))o)(s, c);
            }
        });
        method_setImplementation(m, nw);
        L("[hook] %s -%s (BOOL=%d) blocked=%d limit=%d",
          class_getName(cls), name, (int)give, (int)isBlocked, (int)isLimit);
        return;
    }
    if (r == 'i' || r == 'I') {
        IMP nw = imp_implementationWithBlock(^int(id s, SEL c) {
            @try { return isBlocked ? 0 : 999999; } @catch (NSException *e) {
                return ((int(*)(id, SEL))o)(s, c);
            }
        });
        method_setImplementation(m, nw);
        L("[hook] %s -%s (int)", class_getName(cls), name);
        return;
    }
    if (r == 'q' || r == 'Q' || r == 'l' || r == 'L') {
        IMP nw = imp_implementationWithBlock(^long long(id s, SEL c) {
            @try { return isBlocked ? 0 : 999999999; } @catch (NSException *e) {
                return ((long long(*)(id, SEL))o)(s, c);
            }
        });
        method_setImplementation(m, nw);
        L("[hook] %s -%s (long)", class_getName(cls), name);
        return;
    }
    if (r == 'f') {
        IMP nw = imp_implementationWithBlock(^float(id s, SEL c) {
            @try { return 999999.0f; } @catch (NSException *e) {
                return ((float(*)(id, SEL))o)(s, c);
            }
        });
        method_setImplementation(m, nw);
        L("[hook] %s -%s (float)", class_getName(cls), name);
        return;
    }
    if (r == 'd') {
        IMP nw = imp_implementationWithBlock(^double(id s, SEL c) {
            @try { return 999999.0; } @catch (NSException *e) {
                return ((double(*)(id, SEL))o)(s, c);
            }
        });
        method_setImplementation(m, nw);
        L("[hook] %s -%s (double)", class_getName(cls), name);
        return;
    }
    if (r == '@') {
        IMP nw = imp_implementationWithBlock(^id(id s, SEL c) {
            id orig = ((id(*)(id, SEL))o)(s, c);
            @try {
                if (isBlocked) return @NO;
                if ([orig isKindOfClass:[NSNumber class]]) return @YES;
                if (!orig) return @"premium";
            } @catch (NSException *e) { }
            return orig;
        });
        method_setImplementation(m, nw);
        L("[hook] %s -%s (obj)", class_getName(cls), name);
        return;
    }
}
#endif

// ---------- 宽扫 dump ----------
#if ENABLE_WIDE_DUMP
static void wideDumpClass(Class cls) {
    if (!cls || !classInApp(cls)) return;
    if (gWide > WIDE_CAP) return;
    const char *cn = class_getName(cls);
    if (!hasWord(cn, kMenuWords)) return;
    if (hasWord(cn, (const char *[]){"NS","UI","CA","CF","_","Swift","OS_", NULL})) return;

    NSString *key = [NSString stringWithFormat:@"wide%p", (void *)cls];
    @synchronized (gDone) {
        if ([gDone containsObject:key]) return;
        [gDone addObject:key];
    }

    L("[wide] class %s  super=%s", cn,
      class_getSuperclass(cls) ? class_getName(class_getSuperclass(cls)) : "?");

    unsigned int n = 0;
    Method *ms = class_copyMethodList(cls, &n);
    if (ms) {
        for (unsigned int i = 0; i < n && gWide < WIDE_CAP; i++, gWide++)
            L("[wide]   -%s  (%s)", sel_getName(method_getName(ms[i])),
              method_getTypeEncoding(ms[i]) ?: "?");
        free(ms);
    }
    Class meta = object_getClass(cls);
    unsigned int cn2 = 0;
    Method *cms = meta ? class_copyMethodList(meta, &cn2) : NULL;
    if (cms) {
        for (unsigned int i = 0; i < cn2 && gWide < WIDE_CAP; i++, gWide++)
            L("[wide]   +%s  (%s)", sel_getName(method_getName(cms[i])),
              method_getTypeEncoding(cms[i]) ?: "?");
        free(cms);
    }
}
#endif

static void sweepClass(Class cls) {
    if (!cls || !classInApp(cls)) return;
#if ENABLE_WIDE_DUMP
    @try { wideDumpClass(cls); } @catch (NSException *e) { }
#endif
    if (!hasWord(class_getName(cls), kClassWords)) return;

    NSString *key = [NSString stringWithFormat:@"%p", (void *)cls];
    @synchronized (gDone) {
        if ([gDone containsObject:key]) return;
        [gDone addObject:key];
    }

    L("--- candidate class %s ---", class_getName(cls));

    unsigned int n = 0;
    Method *ms = class_copyMethodList(cls, &n);
    if (ms) {
        for (unsigned int i = 0; i < n; i++)
            L("    -%s  (%s)", sel_getName(method_getName(ms[i])),
              method_getTypeEncoding(ms[i]) ?: "?");
        free(ms);
    }

#if ENABLE_METHOD_SWEEP
    ms = class_copyMethodList(cls, &n);
    if (ms) {
        for (unsigned int i = 0; i < n; i++)
            @try { hookHit(cls, ms[i]); } @catch (NSException *e) { }
        free(ms);
    }
#endif

    Class meta = object_getClass(cls);
    if (meta) {
        unsigned int cn = 0;
        Method *cms = class_copyMethodList(meta, &cn);
        if (cms) {
            for (unsigned int i = 0; i < cn; i++)
                @try { hookHit(cls, cms[i]); } @catch (NSException *e) { }
            free(cms);
        }
    }
}

static void sweepAll(void) {
    if (!gReady) return;
    gSweeps++;
    L("=== sweep #%d start ===", gSweeps);
    @try {
        unsigned int cnt = 0;
        Class *all = objc_copyClassList(&cnt);
        if (all) {
            unsigned int cap = cnt < 60000 ? cnt : 60000;
            for (unsigned int i = 0; i < cap; i++)
                @try { sweepClass(all[i]); } @catch (NSException *e) { }
            free(all);
        }
    } @catch (NSException *e) {
        L("sweep EXC %s", e.name.UTF8String ?: "?");
    }
    L("=== sweep #%d done fixes=%ld wide=%ld ===", gSweeps, gFixes, gWide);
}

// ---------- 安装 ----------
static void startHooks(void) {
    if (gReady) return;
    logOpen();
    installHandlers();

    Class jc = objc_getClass("NSJSONSerialization");
    if (jc) {
#if ENABLE_JSON_HOOK
        Method m = class_getClassMethod(jc, @selector(JSONObjectWithData:options:error:));
        if (m) {
            orig_jsonData = (void *)method_getImplementation(m);
            method_setImplementation(m, (IMP)hook_jsonData);
            L("[install] json data");
        }
        m = class_getClassMethod(jc, @selector(JSONObjectWithStream:options:error:));
        if (m) {
            orig_jsonStream = (void *)method_getImplementation(m);
            method_setImplementation(m, (IMP)hook_jsonStream);
            L("[install] json stream");
        }
#endif
    }

    Class ud = objc_getClass("NSUserDefaults");
    if (ud) {
#if ENABLE_PREFS_HOOK
        Method m;
        m = class_getInstanceMethod(ud, @selector(objectForKey:));
        if (m) { orig_objForKey = (void *)method_getImplementation(m);
                 method_setImplementation(m, (IMP)hook_objForKey); }
        m = class_getInstanceMethod(ud, @selector(boolForKey:));
        if (m) { orig_boolForKey = (void *)method_getImplementation(m);
                 method_setImplementation(m, (IMP)hook_boolForKey); }
        m = class_getInstanceMethod(ud, @selector(integerForKey:));
        if (m) { orig_intForKey = (void *)method_getImplementation(m);
                 method_setImplementation(m, (IMP)hook_intForKey); }
        m = class_getInstanceMethod(ud, @selector(setObject:forKey:));
        if (m) { orig_setObject = (void *)method_getImplementation(m);
                 method_setImplementation(m, (IMP)hook_setObject); }
        m = class_getInstanceMethod(ud, @selector(setBool:forKey:));
        if (m) { orig_setBool = (void *)method_getImplementation(m);
                 method_setImplementation(m, (IMP)hook_setBool); }
        m = class_getInstanceMethod(ud, @selector(setInteger:forKey:));
        if (m) { orig_setInteger = (void *)method_getImplementation(m);
                 method_setImplementation(m, (IMP)hook_setInteger); }
        L("[install] prefs (6 hooks)");
#endif
    }

    if (!gDone)    gDone    = [NSMutableSet set];
    if (!gKeySeen) gKeySeen = [NSMutableSet set];
    gReady = 1;
    L("[install] ready, sweep in 1s");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ sweepAll(); });
}

static void onImage(const struct mach_header *h, intptr_t slide) {
    (void)h; (void)slide;
    static int cnt = 0;
    if (cnt++ > 20) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ sweepAll(); });
}

__attribute__((constructor))
static void igpremium_init(void) {
    @autoreleasepool {
        logOpen();
        L("[ctor] deferred");
        _dyld_register_func_for_add_image(onImage);
        [[NSNotificationCenter defaultCenter]
            addObserverForName:@"UIApplicationDidFinishLaunchingNotification"
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *n) {
            (void)n;
            L("[notify] didFinishLaunching");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                @try { startHooks(); }
                @catch (NSException *e) { L("startHooks EXC %s", e.name.UTF8String ?: "?"); }
            });
        }];
    }
}
