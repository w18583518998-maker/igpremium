// igpremium.m  v3.1  —  完整版，整份替换
// 注意：不要 #import <UIKit/UIKit.h>，Ubuntu runner 没这个头

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <objc/message.h>
#import <signal.h>
#import <unistd.h>
#import <fcntl.h>
#import <string.h>

// ===== 排查开关：崩了先改这里，一次只关一个 =====
#define ENABLE_JSON_HOOK    1
#define ENABLE_PREFS_HOOK   1
#define ENABLE_METHOD_SWEEP 1
#define ENABLE_LIMIT_SWEEP  1

#define JSON_MAX_BYTES   (8u * 1024u * 1024u)
#define FIX_MAX_DEPTH    20
#define FIX_MAX_NODES    100000L
#define LOG_CAP_BYTES    (4u * 1024u * 1024u)

static int          gFd      = -1;
static volatile int gReady   = 0;
static long         gFixes   = 0;
static int          gSweeps  = 0;
static NSString    *gPrefix  = nil;

// ---------- 崩溃安全日志：每条立即 write ----------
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
    L("=== igpremium v3.1 start pid=%d ===", getpid());
}

// ---------- 异常 / 信号兜底 ----------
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

// ---------- 只认主包内的类（v3 扫全 runtime 是崩点） ----------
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

// ---------- 容器修复：重建新容器 + 预算上限（v3 原地改是崩点） ----------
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

// ---------- NSUserDefaults hook ----------
#if ENABLE_PREFS_HOOK
static id   (*orig_objForKey) (id, SEL, NSString *) = NULL;
static BOOL (*orig_boolForKey)(id, SEL, NSString *) = NULL;
static void (*orig_setBool)   (id, SEL, BOOL, NSString *) = NULL;

static BOOL keyIsPremium(NSString *k) {
    if (![k isKindOfClass:[NSString class]] || k.length == 0) return NO;
    static const char *w[] = {"premium","vip","pro","paid","purchase","subscri",
                              "unlock","entitle","membership","isbuy","owned",
                              "adfree","noads","fullversion","ispro","paiduser", NULL};
    NSString *s = k.lowercaseString;
    for (int i = 0; w[i]; i++) if (strstr(s.UTF8String, w[i])) return YES;
    return NO;
}

static id hook_objForKey(id self, SEL _cmd, NSString *k) {
    id v = orig_objForKey(self, _cmd, k);
    if (!gReady || !keyIsPremium(k)) return v;
    L("[prefs] objForKey %s -> premium", k.UTF8String);
    if ([v isKindOfClass:[NSNumber class]]) return @YES;
    if (!v) return @"premium";
    return v;
}

static BOOL hook_boolForKey(id self, SEL _cmd, NSString *k) {
    BOOL v = orig_boolForKey(self, _cmd, k);
    if (!gReady || !keyIsPremium(k)) return v;
    L("[prefs] boolForKey %s %d -> 1", k.UTF8String, (int)v);
    return YES;
}

static void hook_setBool(id self, SEL _cmd, BOOL val, NSString *k) {
    if (gReady && keyIsPremium(k) && !val) {
        L("[prefs] block setBool NO %s", k.UTF8String);
        return;
    }
    orig_setBool(self, _cmd, val, k);
}
#endif

// ---------- 方法扫描 ----------
static NSMutableSet *gDone = nil;

static BOOL hasWord(const char *name, const char **words) {
    if (!name) return NO;
    for (int i = 0; words[i]; i++) if (strstr(name, words[i])) return YES;
    return NO;
}

#if ENABLE_METHOD_SWEEP
static const char *kMethodWords[] = {"premium","isPro","isVip","vip","purchase","subscri",
                                     "entitle","unlock","paid","isFull","owned","isBuy",
                                     "adFree","hasAd","isMember", NULL};
static const char *kLimitWords[]  = {"limit","Limit","max","Max","remaining","Remaining",
                                     "quota","Quota","capacity", NULL};
static const char *kBlockedWords[]= {"reached","shouldLock","isLocked","blocked",
                                     "isExhausted","canUse","denied", NULL};
static const char *kClassWords[]  = {"Premium","Purchase","IAP","Store","Billing",
                                     "Account","User","Member","Subscription","Vip", NULL};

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
        IMP nw = imp_implementationWithBlock(^BOOL(id s, SEL c) {
            @try { return YES; } @catch (NSException *e) {
                return ((BOOL(*)(id, SEL))o)(s, c);
            }
        });
        method_setImplementation(m, nw);
        L("[hook] %s -%s (BOOL) blocked=%d limit=%d",
          class_getName(cls), name, (int)isBlocked, (int)isLimit);
        return;
    }
    if (r == 'i' || r == 'I') {
        IMP nw = imp_implementationWithBlock(^int(id s, SEL c) {
            @try { return 999999; } @catch (NSException *e) {
                return ((int(*)(id, SEL))o)(s, c);
            }
        });
        method_setImplementation(m, nw);
        L("[hook] %s -%s (int)", class_getName(cls), name);
        return;
    }
    if (r == 'q' || r == 'Q' || r == 'l' || r == 'L') {
        IMP nw = imp_implementationWithBlock(^long long(id s, SEL c) {
            @try { return (long long)999999999; } @catch (NSException *e) {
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

static void sweepClass(Class cls) {
    if (!cls || !classInApp(cls)) return;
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
#endif

static void sweepAll(void) {
    if (!gReady) return;
    gSweeps++;
    L("=== sweep #%d start ===", gSweeps);
#if ENABLE_METHOD_SWEEP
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
#endif
    L("=== sweep #%d done fixes=%ld ===", gSweeps, gFixes);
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
        Method m = class_getInstanceMethod(ud, @selector(objectForKey:));
        if (m) {
            orig_objForKey = (void *)method_getImplementation(m);
            method_setImplementation(m, (IMP)hook_objForKey);
        }
        m = class_getInstanceMethod(ud, @selector(boolForKey:));
        if (m) {
            orig_boolForKey = (void *)method_getImplementation(m);
            method_setImplementation(m, (IMP)hook_boolForKey);
        }
        m = class_getInstanceMethod(ud, @selector(setBool:forKey:));
        if (m) {
            orig_setBool = (void *)method_getImplementation(m);
            method_setImplementation(m, (IMP)hook_setBool);
        }
        L("[install] prefs");
#endif
    }

    if (!gDone) gDone = [NSMutableSet set];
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
