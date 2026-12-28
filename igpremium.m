#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <UIKit/UIKit.h>

static NSArray<NSString *> *kWords(void) {
    static NSArray *a; static dispatch_once_t o;
    dispatch_once(&o, ^{
        a = @[@"premium", @"ispro", @"is_pro", @"proaccount", @"pro_user", @"vip",
              @"subscri", @"paid", @"purchas", @"license", @"member", @"entitle",
              @"activat", @"patron", @"donat", @"unlock", @"expire"];
    });
    return a;
}
static BOOL nameHit(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || s.length == 0) return NO;
    s = s.lowercaseString;
    for (NSString *w in kWords()) if ([s rangeOfString:w].location != NSNotFound) return YES;
    return NO;
}
static BOOL isBoolType(const char *t) { return t && t[0] == 'c' && t[1] == '\0'; }
static BOOL retYES(id self, SEL _cmd) { return YES; }

/* ① 启动时扫描运行时:名字命中的 BOOL 方法一律恒返回 YES */
static void hookAll(void) {
    unsigned int ncls = 0; Class *cs = objc_copyClassList(&ncls);
    for (unsigned i = 0; i < ncls; i++) {
        Class cls = cs[i]; if (!cls) continue;
        NSString *cn = [NSStringFromClass(cls) lowercaseString];
        if (!([cn containsString:@"iosgods"] || [cn containsString:@"menu"] ||
              [cn containsString:@"account"] || [cn containsString:@"user"] ||
              [cn containsString:@"pro"])) continue;
        unsigned int nm = 0; Method *ms = class_copyMethodList(cls, &nm);
        for (unsigned j = 0; j < nm; j++) {
            SEL sel = method_getName(ms[j]);
            if (!isBoolType(method_getTypeEncoding(ms[j]))) continue;
            NSString *sn = NSStringFromSelector(sel);
            if (!nameHit(sn)) continue;
            Method gm = class_getInstanceMethod(cls, sel);
            if (gm) { method_setImplementation(gm, (IMP)retYES);
                      NSLog(@"[IGpremium] hook -%@ %@ -> YES", cn, sn); }
        }
        free(ms);
    }
    free(cs);
}

/* ② 递归把字典里的会员字段改成真 */
static void fixDict(NSMutableDictionary *d, int depth) {
    if (depth > 8) return;
    for (NSString *k in [d allKeys]) {
        id v = d[k];
        if (nameHit(k)) {
            if ([v isKindOfClass:[NSNumber class]]) {
                if (CFGetTypeID((__bridge CFTypeRef)v) == CFBooleanGetTypeID()) d[k] = @YES;
                else if ([v integerValue] == 0) d[k] = @1;
            } else if ([v isKindOfClass:[NSString class]] &&
                       ([(NSString *)v isEqualToString:@"0"] ||
                        [(NSString *)v caseInsensitiveCompare:@"false"] == NSOrderedSame)) {
                d[k] = @"true";
            }
        }
        id nv = d[k];
        if ([nv isKindOfClass:[NSDictionary class]]) fixDict((NSMutableDictionary *)nv, depth + 1);
        if ([nv isKindOfClass:[NSArray class]])
            for (id e in (NSArray *)nv)
                if ([e isKindOfClass:[NSDictionary class]]) fixDict(e, depth + 1);
    }
}

static void hookJSON(void) {
    Class c = NSClassFromString(@"NSJSONSerialization");
    SEL sel = @selector(JSONObjectWithData:options:error:);
    Method m = class_getClassMethod(c, sel);
    if (!m) return;
    typedef id (*Fn)(id, SEL, NSData *, NSUInteger, NSError **);
    static Fn gOrig = NULL;
    gOrig = (Fn)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(
        ^id(id self_, NSData *data, NSUInteger opts, NSError **err) {
            id obj = gOrig(self_, sel, data, opts, err);
            if ([obj isKindOfClass:[NSDictionary class]])
                fixDict((NSMutableDictionary *)obj, 0);
            return obj;
        }));
}

/* ③ NSUserDefaults 里的会员缓存键 */
static void hookPrefs(void) {
    Class d = [NSUserDefaults class];
    SEL sel = @selector(boolForKey:);
    Method m = class_getInstanceMethod(d, sel);
    if (m) {
        typedef BOOL (*Fn)(id, SEL, NSString *);
        static Fn gOrig = NULL;
        gOrig = (Fn)method_getImplementation(m);
        method_setImplementation(m, imp_implementationWithBlock(
            ^BOOL(id self_, NSString *k) {
                if (nameHit(k)) return YES;
                return gOrig(self_, sel, k);
            }));
    }
}

/* ④ 同时开启功能数上限 */
static void hookLimit(void) {
    unsigned int ncls = 0; Class *cs = objc_copyClassList(&ncls);
    for (unsigned i = 0; i < ncls; i++) {
        Class cls = cs[i]; if (!cls) continue;
        unsigned int nm = 0; Method *ms = class_copyMethodList(cls, &nm);
        for (unsigned j = 0; j < nm; j++) {
            SEL s = method_getName(ms[j]);
            NSString *sn = [NSStringFromSelector(s) lowercaseString];
            if (!([sn containsString:@"limit"] || [sn containsString:@"canenable"] ||
                  [sn containsString:@"allowenable"] || [sn containsString:@"maxfeature"] ||
                  [sn containsString:@"canswitch"])) continue;
            if (isBoolType(method_getTypeEncoding(ms[j])))
                method_setImplementation(ms[j], (IMP)retYES);
        }
        free(ms);
    }
    free(cs);
}

__attribute__((constructor)) static void igpremium_init(void) {
    @autoreleasepool {
        hookJSON(); hookPrefs(); hookAll(); hookLimit();
        for (int i = 1; i <= 3; i++)
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, i * 2 * NSEC_PER_SEC),
                           dispatch_get_main_queue(), ^{ hookAll(); hookLimit(); });
    }
}
