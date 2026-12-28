#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <dlfcn.h>
#import <unistd.h>
#import <signal.h>
#import <stdarg.h>
#import <string.h>
#import <stdlib.h>
#import <fcntl.h>
#import <sys/stat.h>
#import <dispatch/dispatch.h>

#define LOG_MAX_BYTES   (6 * 1024 * 1024)
#define UDEF_MAX_LINES  3000
#define WIDE_MAX_METHODS 60

static int gFd = -1;
static NSString *gLogPath = nil;
static NSString *gAppPath = nil;
static BOOL gSwept = NO;

static void logOpen(void) {
    @autoreleasepool {
        NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
        if (dirs.count == 0) return;
        NSString *dir = dirs[0];
        gLogPath = [dir stringByAppendingPathComponent:@"igpremium_dump.txt"];
        struct stat st;
        if (stat(gLogPath.UTF8String, &st) == 0 && st.st_size > LOG_MAX_BYTES) {
            unlink(gLogPath.UTF8String);
        }
        gFd = open(gLogPath.UTF8String, O_WRONLY | O_CREAT | O_APPEND, 0644);
    }
}

static void L(NSString *fmt, ...) {
    if (gFd < 0) return;
    @autoreleasepool {
        va_list ap;
        va_start(ap, fmt);
        NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
        va_end(ap);
        if (!s) return;
        NSString *line = [s stringByAppendingString:@"\n"];
        NSData *d = [line dataUsingEncoding:NSUTF8StringEncoding];
        if (d && d.length) {
            const char *p = (const char *)d.bytes;
            size_t left = d.length;
            while (left > 0) {
                ssize_t n = write(gFd, p, left);
                if (n <= 0) break;
                p += n;
                left -= (size_t)n;
            }
        }
    }
}

static void onSignal(int sig) {
    char buf[96];
    int n = snprintf(buf, sizeof(buf), "\n=== SIGNAL %d ===\n", sig);
    if (gFd >= 0 && n > 0) write(gFd, buf, (size_t)n);
    signal(sig, SIG_DFL);
    raise(sig);
}

static void onException(NSException *e) {
    L(@"=== UNCAUGHT EXCEPTION name=%@ ===", e.name);
    L(@"=== reason=%@ ===", e.reason);
    NSArray *cs = [e callStackSymbols];
    for (NSString *s in cs) L(@"  %@", s);
}

static void installHandlers(void) {
    NSSetUncaughtExceptionHandler(&onException);
    signal(SIGSEGV, onSignal);
    signal(SIGABRT, onSignal);
    signal(SIGBUS, onSignal);
    signal(SIGILL, onSignal);
    signal(SIGFPE, onSignal);
}

static BOOL classInApp(Class c) {
    if (!c || !gAppPath) return NO;
    const char *img = class_getImageName(c);
    if (!img) return NO;
    NSString *p = [NSString stringWithUTF8String:img];
    if (!p) return NO;
    return [p hasPrefix:gAppPath];
}

static void dumpUDefaults(void) {
    @autoreleasepool {
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSDictionary *rep = [ud dictionaryRepresentation];
        L(@"[udef] count=%lu", (unsigned long)rep.count);
        int n = 0;
        for (NSString *k in rep) {
            if (n++ >= UDEF_MAX_LINES) { L(@"[udef] ...truncated"); break; }
            id v = rep[k];
            L(@"[udef] %@ = %@", k, v);
        }
    }
}

static void dumpPrefsFiles(void) {
    @autoreleasepool {
        NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES);
        if (dirs.count == 0) return;
        NSString *pref = [dirs[0] stringByAppendingPathComponent:@"Preferences"];
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray *items = [fm contentsOfDirectoryAtPath:pref error:nil];
        L(@"[prefsfile] dir=%@ count=%lu", pref, (unsigned long)items.count);
        for (NSString *it in items) L(@"[prefsfile] %@", it);
    }
}

static void wideDumpClass(Class c) {
    @autoreleasepool {
        const char *cn = class_getName(c);
        if (!cn) return;
        NSString *name = [NSString stringWithUTF8String:cn];
        if (!name) return;
        if ([name hasPrefix:@"NS"] || [name hasPrefix:@"UI"] || [name hasPrefix:@"CA"] ||
            [name hasPrefix:@"CF"] || [name hasPrefix:@"CG"] || [name hasPrefix:@"OS_"] ||
            [name hasPrefix:@"Swift."] || [name hasPrefix:@"__NS"]) return;
        unsigned int mc = 0;
        Method *ms = class_copyMethodList(c, &mc);
        L(@"[wide] class %@ methods=%u", name, mc);
        for (unsigned int i = 0; i < mc && i < WIDE_MAX_METHODS; i++) {
            L(@"[wide]   - %s", sel_getName(method_getName(ms[i])));
        }
        if (mc > WIDE_MAX_METHODS) L(@"[wide]   ... +%u more", mc - WIDE_MAX_METHODS);
        if (ms) free(ms);
    }
}

static void sweepAll(void) {
    if (gSwept) return;
    gSwept = YES;
    int count = objc_getClassList(NULL, 0);
    L(@"[wide] runtime classes=%d", count);
    if (count <= 0 || count > 80000) return;
    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
    if (!classes) return;
    count = objc_getClassList(classes, count);
    int hit = 0;
    for (int i = 0; i < count; i++) {
        Class c = classes[i];
        if (!classInApp(c)) continue;
        wideDumpClass(c);
        hit++;
    }
    L(@"[wide] app classes=%d", hit);
    free(classes);
}

static void onImage(const struct mach_header *mh, intptr_t slide) {
    @autoreleasepool {
        Dl_info info;
        if (dladdr((void *)mh, &info) && info.dli_fname) {
            NSString *p = [NSString stringWithUTF8String:info.dli_fname];
            if (p && gAppPath && [p hasPrefix:gAppPath]) L(@"[img] %@", p);
        }
    }
}

__attribute__((constructor)) static void igp_init(void) {
    @autoreleasepool {
        logOpen();
        L(@"=== igpremium v3.4 start ===");
        gAppPath = [[NSBundle mainBundle] bundlePath];
        L(@"[env] app=%@", gAppPath);
        installHandlers();
        _dyld_register_func_for_add_image(onImage);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            L(@"[env] sweep begin");
            dumpUDefaults();
            dumpPrefsFiles();
            sweepAll();
            L(@"[env] sweep done");
        });
    }
}
