#include <xpc/xpc.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <spawn.h>
#import <sys/wait.h>
#import <sys/types.h>
#import <errno.h>
#import <signal.h>
#import <sys/stat.h>
#import <unistd.h>

#include "IOSBootstrap.h"

extern char **environ;

extern int posix_spawnattr_set_persona_np(
    posix_spawnattr_t * __restrict,
    uid_t,
    uint32_t
);

extern int posix_spawnattr_set_persona_uid_np(
    posix_spawnattr_t * __restrict,
    uid_t
);

extern int posix_spawnattr_set_persona_gid_np(
    posix_spawnattr_t * __restrict,
    gid_t
);

#ifndef POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE
#define POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE 1
#endif

static int LRSpawnRoot(
    NSString *path,
    NSArray<NSString *> *arguments
) {
    if (path.length == 0) {
        return ENOENT;
    }

    NSMutableArray<NSString *> *args =
        [arguments mutableCopy];

    [args insertObject:path atIndex:0];

    NSUInteger count = args.count;
    char **argv =
        calloc(count + 1, sizeof(char *));

    if (!argv) {
        return ENOMEM;
    }

    for (NSUInteger index = 0; index < count; index++) {
        argv[index] =
            strdup(args[index].UTF8String);
    }

    argv[count] = NULL;

    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);

    posix_spawnattr_set_persona_np(
        &attr,
        99,
        POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE
    );

    posix_spawnattr_set_persona_uid_np(
        &attr,
        0
    );

    posix_spawnattr_set_persona_gid_np(
        &attr,
        0
    );

    pid_t child = 0;

    int spawnResult = posix_spawn(
        &child,
        path.UTF8String,
        NULL,
        &attr,
        argv,
        environ
    );

    posix_spawnattr_destroy(&attr);

    for (NSUInteger index = 0; index < count; index++) {
        free(argv[index]);
    }

    free(argv);

    if (spawnResult != 0) {
        return spawnResult;
    }

    int status = 0;

    if (waitpid(child, &status, 0) < 0) {
        return errno != 0 ? errno : ECHILD;
    }

    if (WIFEXITED(status)) {
        return WEXITSTATUS(status);
    }

    if (WIFSIGNALED(status)) {
        return 128 + WTERMSIG(status);
    }

    return ECHILD;
}

static NSString *LRPtraceJITPath(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    NSArray<NSString *> *helperNames =
        @[@"ts_ptrace_jit", @"jb_ptrace_jit"];

    for (NSString *name in helperNames) {
        NSString *root = [
            bundle.bundlePath
            stringByAppendingPathComponent:name
        ];

        if ([
            NSFileManager.defaultManager
            isExecutableFileAtPath:root
        ]) {
            return root;
        }

        NSURL *auxiliary =
            [bundle URLForAuxiliaryExecutable:name];

        if (auxiliary.path.length > 0 &&
            [
                NSFileManager.defaultManager
                isExecutableFileAtPath:auxiliary.path
            ]) {
            return auxiliary.path;
        }
    }

    return nil;
}

static JITRuntimeInfo LRRuntimeInfo(void) {
    NSOperatingSystemVersion version =
        NSProcessInfo.processInfo.operatingSystemVersion;

    DeviceOSVersion osVersion = {
        .majorVersion =
            (int32_t)version.majorVersion,
        .minorVersion =
            (int32_t)version.minorVersion,
        .patchVersion =
            (int32_t)version.patchVersion
    };

    JITRuntimeInfo info = {
        .hasTXMSupport = 0,
        .deviceOSVersion = osVersion
    };

    return info;
}

static void LRReportDisabled(int32_t pid) {
    ReportJITStatusForChild(
        pid,
        false,
        LRRuntimeInfo()
    );
}

#define LR_CS_OPS_STATUS 0
#define LR_CS_DEBUGGED 0x10000000
extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);

// Written by the Swift side: app states only, never page data.
extern void LegacyRelayGeckoLogWrite(const char *event);

// Gecko's page process waits at most 5 seconds for our answer, then runs
// without JIT until it ends, whatever we report later.
static const double LRChildWaitLimitMS = 4000.0;
static const int LRMaximumRestarts = 2;

static int32_t LRReadyPID = 0;
static int LRRestarts = 0;

static dispatch_queue_t LRStateQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("com.zirka.legacyrelay.ts-jit-state", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static BOOL LRJITWanted(void) {
    return [NSUserDefaults.standardUserDefaults boolForKey:@"LegacyRelay.JIT.enabled"];
}

static void LRLog(NSString *event) {
    LegacyRelayGeckoLogWrite(event.UTF8String);
}

static void LRPublishState(NSString *state, NSString *detail) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:state forKey:@"LegacyRelay.JIT.state"];
    [defaults setObject:detail forKey:@"LegacyRelay.JIT.detail"];
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:
            @"LegacyRelay.JITStatusDidChange" object:nil];
    });
}

// 1 = JIT is really allowed in that process, 0 = it is not, -1 = unknown.
static int LRProcessAllowsJIT(int32_t pid) {
    uint32_t flags = 0;
    if (csops(pid, LR_CS_OPS_STATUS, &flags, sizeof(flags)) != 0) {
        return -1;
    }
    return (flags & LR_CS_DEBUGGED) != 0 ? 1 : 0;
}

static BOOL LRHelperCouldNotStart(int result) {
    return result == EACCES || result == ENOENT || result == ENOEXEC ||
        result == 126 || result == 127;
}

static int LRRunHelper(NSString *helper, int32_t pid) {
    NSArray<NSString *> *arguments = @[[NSString stringWithFormat:@"%d", pid]];
    int result = LRSpawnRoot(helper, arguments);
    if (!LRHelperCouldNotStart(result)) {
        return result;
    }
    // Same fallback as upstream Reynard: start the helper from a private copy.
    NSString *copy = [NSTemporaryDirectory()
        stringByAppendingPathComponent:helper.lastPathComponent];
    NSFileManager *files = NSFileManager.defaultManager;
    [files removeItemAtPath:copy error:nil];
    if (![files copyItemAtPath:helper toPath:copy error:nil]) {
        return result;
    }
    chmod(copy.fileSystemRepresentation, 0755);
    LRLog([NSString stringWithFormat:@"jit helper retried from a copy, first result=%d", result]);
    return LRSpawnRoot(copy, arguments);
}

static void LREnableJITForTabPID(int32_t pid, CFAbsoluteTime started) {
    if (pid <= 0) {
        return;
    }

    NSString *helper = LRPtraceJITPath();
    int result = ENOENT;
    int allowed = 0;
    if (helper.length > 0) {
        result = LRRunHelper(helper, pid);
        allowed = LRProcessAllowsJIT(pid);
        if (result != 0 || allowed == 0) {
            usleep(80000);
            result = LRRunHelper(helper, pid);
            allowed = LRProcessAllowsJIT(pid);
        }
    }

    // Never tell a page to use JIT when iOS does not allow it: it would crash.
    BOOL enabled = result == 0 && allowed != 0;
    ReportJITStatusForChild(pid, enabled, LRRuntimeInfo());
    double elapsed = (CFAbsoluteTimeGetCurrent() - started) * 1000.0;
    BOOL late = elapsed > LRChildWaitLimitMS;
    LRLog([NSString stringWithFormat:
        @"jit pid=%d helper=%d allowed=%d ms=%.0f late=%d",
        pid, result, allowed, elapsed, late]);

    if (enabled && !late) {
        dispatch_sync(LRStateQueue(), ^{ LRReadyPID = pid; });
        LRPublishState(@"active", [NSString stringWithFormat:@"Ready in %.0f ms", elapsed]);
        return;
    }

    __block BOOL restart = NO;
    if (LRJITWanted()) {
        dispatch_sync(LRStateQueue(), ^{
            if (LRRestarts < LRMaximumRestarts) {
                LRRestarts++;
                restart = YES;
            }
        });
    }
    if (restart) {
        // This process will never have JIT. End it, so that a new one can.
        int killed = kill(pid, SIGKILL);
        LRLog([NSString stringWithFormat:@"jit page process restarted, kill=%d", killed]);
        usleep(200000);
        LRPublishState(@"restarting", @"Starting a new page process.");
        return;
    }
    LRPublishState(@"failed", [NSString stringWithFormat:
        @"helper=%d allowed=%d ms=%.0f", result, allowed, elapsed]);
}

@interface LegacyRelayTrollStoreJIT : NSObject
@property(nonatomic, strong) id token;
@end

@implementation LegacyRelayTrollStoreJIT

- (instancetype)init {
    self = [super init];

    if (!self) {
        return nil;
    }

    self.token = [
        NSNotificationCenter.defaultCenter
        addObserverForName:@"GeckoRuntime.ChildProcessDidStart"
        object:nil
        queue:nil // Never wait for a busy main thread: the page is counting.
        usingBlock:^(NSNotification *notification) {
            CFAbsoluteTime started = CFAbsoluteTimeGetCurrent();
            NSNumber *pidValue =
                notification.userInfo[@"pid"];

            NSString *processType =
                notification.userInfo[@"processType"];

            if (![
                pidValue
                isKindOfClass:NSNumber.class
            ] ||
                ![
                    processType
                    isKindOfClass:NSString.class
                ]) {
                return;
            }

            int32_t pid =
                pidValue.intValue;

            NSString *normalized = [
                processType
                stringByTrimmingCharactersInSet:
                    NSCharacterSet
                        .whitespaceAndNewlineCharacterSet
            ].lowercaseString;

            if (![
                normalized
                isEqualToString:@"tab"
            ]) {
                LRReportDisabled(pid);
                return;
            }

            dispatch_async(
                dispatch_get_global_queue(
                    QOS_CLASS_USER_INITIATED,
                    0
                ),
                ^{
                    LREnableJITForTabPID(pid, started);
                }
            );
        }
    ];

    NSLog(
        @"LegacyRelay JIT: child-process observer installed"
    );

    return self;
}

@end

static LegacyRelayTrollStoreJIT *LRJITController = nil;

__attribute__((constructor))
static void LegacyRelayStartTrollStoreJITParity(void) {
    @autoreleasepool {
        LRJITController =
            [LegacyRelayTrollStoreJIT new];
    }
}

// Expose the ABI already used by the newer Swift status model.
// TrollStore does NOT need a pairing file, VPN, or RPPairing to attach JIT.
void LegacyRelaySetBuiltInJITEnabled(int32_t value) {
    BOOL enabled = value != 0;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setBool:enabled forKey:@"LegacyRelay.JIT.enabled"];
    __block int32_t ready = 0;
    dispatch_sync(LRStateQueue(), ^{
        // Keep the result of a page process that is already running with JIT:
        // it will not be announced again.
        if (LRReadyPID > 0 && kill(LRReadyPID, 0) == 0 &&
            LRProcessAllowsJIT(LRReadyPID) != 0) {
            ready = LRReadyPID;
        } else {
            LRReadyPID = 0;
        }
    });
    if (!enabled) {
        LRPublishState(@"off", @"JIT disabled.");
    } else if (ready > 0) {
        LRPublishState(@"active", @"A page process with JIT is already running.");
    } else {
        LRPublishState(@"waiting", @"Waiting for a Gecko tab process.");
    }
}
