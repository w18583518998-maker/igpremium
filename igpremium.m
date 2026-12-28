#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <dlfcn.h>
#import <string.h>
#import <stdarg.h>

#define LOG_FILE [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/igpremium_dump.txt"]
#define LOG_MAX  8388608ULL
#define BIGVAL   999999

static NSLock *gLock = nil;
static BOOL    gGone = NO;

static void L(NSString *fmt, ...) {
    if (gGone) return;
    va_list ap; va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    [gLock lock];
    @autoreleasepool {
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:LOG_FILE])
            [fm createFileAtPath:LOG_FILE contents:[NSData data] attributes:nil];
        NSDictionary *at = [fm attributesOfItemAtPath:LOG_FILE error:nil];
        if ([[at objectForKey:NSFileSize] unsignedLongLongValue] > LOG_MAX) { gGone = YES; [gLock unlock]; return; }
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:LOG_FILE];
        [fh seekToEndOfFile];
        [fh writeData:[s dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    }
    [gLock unlock];
}

static void swz(Class c, SEL s, IMP n, IMP *o) {
    if (!c || !s) return;
    Method m = class_getInstanceMethod(c, s);
    if (!m) return;
    if (o && !*o) *o = method_getImplementation(m);
    method_setImplementation(m, n);
}

/* 便宜的键名过滤：先看 cstring，命中才做字符串操作 */
static BOOL susKey(id k) {
    if (![k isKindOfClass:[NSString class]]) return NO;
    NSUInteger len = [(NSString *)k length];
    if (len < 4 || len > 72) return NO;
    const char *c = [(NSString *)k UTF8String];
    if (!c) return NO;
    if (strncasecmp(c, "cheat", 5) == 0)  return YES;
    if (strncasecmp(c, "vip", 3) == 0)    return YES;
    if (strncasecmp(c, "entitle", 7) == 0) return YES;
    if (strcasestr(c, "limit"))    return YES;
    if (strcasestr(c, "premium"))  return YES;
    if (strcasestr(c, "unlock"))   return YES;
    if (strcasestr(c, "subscri"))  return YES;
    if (strcasestr(c, "purchase")) return YES;
    return NO;
}

static BOOL isCheatLimitKey(id k) {
    if (![k isKindOfClass:[NSString class]]) return NO;
    return [[(NSString *)k lowercaseString] rangeOfString:@"cheatlimit"].location != NSNotFound;
}

/* ================= UserDefaults ================= */
static IMP gOUDInt = NULL, gOUDBool = NULL, gOUDObj = NULL, gOUDSet = NULL, gOUDDict = NULL;

static long myUDInt(id self, SEL _cmd, NSString *k) {
    long v = ((long(*)(id, SEL, NSString *))gOUDInt)(self, _cmd, k);
    if (susKey(k)) L(@"[UD-int]  %@ = %ld\n", k, v);
    if (isCheatLimitKey(k)) { L(@"[UD-int]  FORCE %@ %ld -> %d\n", k, v, BIGVAL); return BIGVAL; }
    return v;
}

static BOOL myUDBool(id self, SEL _cmd, NSString *k) {
    BOOL v = ((BOOL(*)(id, SEL, NSString *))gOUDBool)(self, _cmd, k);
    if (susKey(k)) L(@"[UD-bool] %@ = %d\n", k, (int)v);
    return v;
}

static id myUDObj(id self, SEL _cmd, NSString *k) {
    id v = ((id(*)(id, SEL, NSString *))gOUDObj)(self, _cmd, k);
    if (susKey(k)) L(@"[UD-obj]  %@ = %@\n", k, v);
    if (isCheatLimitKey(k) && [v isKindOfClass:[NSNumber class]]) {
        L(@"[UD-obj]  FORCE %@ -> %d\n", k, BIGVAL);
        return [NSNumber numberWithInt:BIGVAL];
    }
    return v;
}

static void myUDSet(id self, SEL _cmd, id v, NSString *k) {
    if (susKey(k)) L(@"[UD-set]  %@ = %@\n", k, v);
    ((void(*)(id, SEL, id, NSString *))gOUDSet)(self, _cmd, v, k);
}

static NSDictionary *myUDDict(id self, SEL _cmd) {
    NSDictionary *d = ((NSDictionary *(*)(id, SEL))gOUDDict)(self, _cmd);
    @try {
        L(@"[UD-DUMP] %lu keys\n", (unsigned long)d.count);
        for (id k in d) { if (susKey(k)) L(@"   %@ = %@\n", k, [d objectForKey:k]); }
    } @catch (NSException *e) {}
    return d;
}

/* ================= NSDictionary ================= */
static IMP gDObj = NULL, gDSet = NULL;

static id myDObj(id self, SEL _cmd, id k) {
    id v = ((id(*)(id, SEL, id))gDObj)(self, _cmd, k);
    if (susKey(k)) {
        L(@"[DICT] %s[%@] = %@\n", class_getName([self class]), k, v);
        if (isCheatLimitKey(k) && [v isKindOfClass:[NSNumber class]]) {
            L(@"[DICT] FORCE %@ -> %d\n", k, BIGVAL);
            return [NSNumber numberWithInt:BIGVAL];
        }
    }
    return v;
}

static void myDSet(id self, SEL _cmd, id v, id k) {
    if (susKey(k)) L(@"[DICT-SET] %s[%@] = %@\n", class_getName([self class]), k, v);
    ((void(*)(id, SEL, id, id))gDSet)(self, _cmd, v, k);
}

/* ================= JSON ================= */
static IMP gJData = NULL, gJObj = NULL;

static NSData *myJData(id self, SEL _cmd, id obj, NSInteger opt, NSError **err) {
    NSData *d = ((NSData *(*)(id, SEL, id, NSInteger, NSError **))gJData)(self, _cmd, obj, opt, err);
    @try {
        if (d.length < 200000) {
            NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
            if (s && ([s rangeOfString:@"cheat" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                      [s rangeOfString:@"vip" options:NSCaseInsensitiveSearch].location != NSNotFound))
                L(@"[JSON-OUT] %@\n", [s substringToIndex:MIN(s.length, 700)]);
        }
    } @catch (NSException *e) {}
    return d;
}

static id myJObj(id self, SEL _cmd, NSData *data, NSInteger opt, NSError **err) {
    @try {
        if (data.length < 200000) {
            const char *p = (const char *)data.bytes;
            size_t n = data.length;
            BOOL hit = NO;
            if (memmem(p, n, "cheat", 5)) hit = YES;
            if (!hit && memmem(p, n, "Cheat", 5)) hit = YES;
            if (!hit && memmem(p, n, "vip", 3)) hit = YES;
            if (!hit && memmem(p, n, "ViP", 3)) hit = YES;
            if (hit) {
                NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                if (!s) s = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
                if (s) L(@"[JSON-IN] %@\n", [s substringToIndex:MIN(s.length, 700)]);
            }
        }
    } @catch (NSException *e) {}
    return ((id(*)(id, SEL, NSData *, NSInteger, NSError **))gJObj)(self, _cmd, data, opt, err);
}

/* ================= 文件读取 ================= */
static IMP gDFile = NULL;

static id myDFile(id self, SEL _cmd, NSString *p) {
    @try {
        if ([p isKindOfClass:[NSString class]]) {
            NSString *low = [p lowercaseString];
            if ([low rangeOfString:@"vip"].location != NSNotFound ||
                [low rangeOfString:@"authent"].location != NSNotFound ||
                [low rangeOfString:@"entitle"].location != NSNotFound ||
                [low rangeOfString:@"igg"].location != NSNotFound ||
                [low rangeOfString:@"cheat"].location != NSNotFound ||
                [low rangeOfString:@"iosgods"].location != NSNotFound)
                L(@"[FILE] %@\n", p);
        }
    } @catch (NSException *e) {}
    return ((id(*)(id, SEL, NSString *))gDFile)(self, _cmd, p);
}

/* ================= 安装 ================= */
static void installAll(void) {
    Class ud = [NSUserDefaults class];
    swz(ud, @selector(integerForKey:), (IMP)myUDInt,  &gOUDInt);
    swz(ud, @selector(boolForKey:),    (IMP)myUDBool, &gOUDBool);
    swz(ud, @selector(objectForKey:),  (IMP)myUDObj,  &gOUDObj);
    swz(ud, @selector(setObject:forKey:), (IMP)myUDSet, &gOUDSet);
    swz(ud, @selector(dictionaryRepresentation), (IMP)myUDDict, &gOUDDict);

    NSArray *dcls = @[@"NSDictionary", @"NSMutableDictionary", @"__NSDictionaryI",
                      @"__NSDictionaryM", @"__NSCFDictionary", @"__NSDictionary0"];
    for (NSString *n in dcls) {
        Class c = NSClassFromString(n);
        if (!c) continue;
        swz(c, @selector(objectForKey:), (IMP)myDObj, &gDObj);
        swz(c, @selector(setObject:forKey:), (IMP)myDSet, &gDSet);
    }

    Class js = NSClassFromString(@"NSJSONSerialization");
    if (js) {
        swz(object_getClass(js), @selector(dataWithJSONObject:options:error:), (IMP)myJData, &gJData);
        swz(object_getClass(js), @selector(JSONObjectWithData:options:error:), (IMP)myJObj, &gJObj);
    }

    swz([NSData class], @selector(dataWithContentsOfFile:), (IMP)myDFile, &gDFile);
    L(@"[hook] installed\n");
}

__attribute__((constructor))
static void init_dylib(void) {
    gLock = [[NSLock alloc] init];
    L(@"\n\n===== igpremium v3.7 start %@ =====\n", [NSDate date]);
    installAll();
    for (int i = 1; i <= 8; i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((4.0 * i) * NSEC_PER_SEC)),
                       dispatch_get_global_queue(0, 0), ^{
            @autoreleasepool {
                [[NSUserDefaults standardUserDefaults] dictionaryRepresentation];
                if (i == 2 || i == 5) {
                    L(@"--- listing prefs dirs ---\n");
                    NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES);
                    for (NSString *d in dirs) {
                        NSFileManager *fm = [NSFileManager defaultManager];
                        NSArray *files = [fm contentsOfDirectoryAtPath:[d stringByAppendingPathComponent:@"Preferences"] error:nil];
                        for (NSString *f in files) L(@"   pref: %@\n", f);
                    }
                }
            }
        });
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(34.0 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(0, 0), ^{ L(@"===== v3.7 idle =====\n"); });
}
