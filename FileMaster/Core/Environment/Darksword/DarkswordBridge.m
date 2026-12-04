//
//  DarkswordBridge.m
//  FileMaster
//
//  集成层：把 lara 的 kexploit 流程串成一次调用。
//  exploit 逻辑全部来自 vendor 的 larakit/（darksword.m / offsets.m / utils.m / sbx.m），
//  本文件只做编排与日志转发，不包含漏洞利用技术本身。
//

#import "DarkswordBridge.h"
#import <sys/sysctl.h>
#import "darksword.h"
#import "offsets.h"
#import "utils.h"
#import "sbx.h"
#import "decrypt.h"

// persistence.h 声明的两个符号（launchd 端口转移/恢复）。
// FileMaster 的集成范围是「仅本进程、无持久化」：不向 launchd 注册 mach 服务，
// 也不从 launchd 恢复旧原语。桩返回 false 即让 ds_run 走全新 exploit 路径，
// 成功后仅记录失败日志并继续（与 lara 的非持久化行为等价）。
bool transfer_krw_to_launchd(void) { return false; }
bool recover_krw_primitives(void) { return false; }

static DarkswordLogBlock gLogBlock = nil;
static DarkswordProgressBlock gProgressBlock = nil;

static void bridge_log_trampoline(const char *message) {
    DarkswordLogBlock block = gLogBlock;
    if (block && message) {
        block([NSString stringWithUTF8String:message]);
    }
}

static void bridge_progress_trampoline(double progress) {
    DarkswordProgressBlock block = gProgressBlock;
    if (block) {
        block(progress);
    }
}

@implementation DarkswordBridge

// 找内置内核缓存资源（bundle 根，kernelcache_<machine>_<build> / 机型前缀 / 唯一兜底）
+ (NSURL *)bundledKernelcacheURL {
    char buf[128] = {0};
    size_t sz = sizeof(buf) - 1;
    NSString *machine = @"", *build = @"";
    if (sysctlbyname("hw.machine", buf, &sz, NULL, 0) == 0) machine = [NSString stringWithUTF8String:buf];
    sz = sizeof(buf) - 1;
    if (sysctlbyname("kern.osversion", buf, &sz, NULL, 0) == 0) build = [NSString stringWithUTF8String:buf];

    NSBundle *bundle = [NSBundle mainBundle];
    // 资源统一用 .img4 扩展名（无扩展名大文件会触发部分侧载工具
    // 的 CodeResources 处理异常，导致安装后启动即崩）。
    // 1) 精确匹配 kernelcache_<machine>_<build>.img4
    NSURL *pick = [bundle URLForResource:
                   [NSString stringWithFormat:@"kernelcache_%@_%@", machine, build]
                                          withExtension:@"img4"];
    // 2) 机型前缀匹配 kernelcache_<machine>_*.img4
    if (!pick) {
        NSArray *all = [bundle URLsForResourcesWithExtension:@"img4" subdirectory:nil];
        NSString *mprefix = [NSString stringWithFormat:@"kernelcache_%@_", machine];
        for (NSURL *u in all) {
            if ([[u lastPathComponent] hasPrefix:mprefix]) { pick = u; break; }
        }
    }
    // 3) 兜底：唯一内置缓存（XPF 解析不匹配会安全失败，不会 panic）
    if (!pick) {
        NSArray *all = [bundle URLsForResourcesWithExtension:@"img4" subdirectory:nil];
        NSMutableArray *kcs = [NSMutableArray array];
        for (NSURL *u in all) {
            if ([[u lastPathComponent] hasPrefix:@"kernelcache_"]) [kcs addObject:u];
        }
        if (kcs.count == 1) pick = kcs.firstObject;
    }
    return pick;
}

+ (BOOL)hasKernelcacheFile {
    return [[NSFileManager defaultManager] fileExistsAtPath:[self kernelcachePath]];
}

+ (NSString *)kernelcachePath {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [docs stringByAppendingPathComponent:@"kernelcache"];
}

// Documents/kernelcache 存在即返回 YES；缺失时从内置资源拷入。
+ (BOOL)provideOfflineKernelcache {
    return [self provideOfflineKernelcacheWithForce:NO];
}

+ (BOOL)provideOfflineKernelcacheWithForce:(BOOL)force {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dst = [self kernelcachePath];
    if ([fm fileExistsAtPath:dst] && !force) return YES; // 已有（导入或历史下载）

    NSURL *pick = [self bundledKernelcacheURL];
    if (!pick) return NO; // 无内置缓存

    // force 时先移走现有文件（残缺/不匹配），失败保留原文件不破坏用户数据
    if ([fm fileExistsAtPath:dst]) {
        NSString *backup = [dst stringByAppendingPathExtension:@"user"];
        if ([fm fileExistsAtPath:backup]) [fm removeItemAtPath:backup error:nil];
        [fm moveItemAtPath:dst toPath:backup error:nil];
    }
    NSError *err = nil;
    if (![fm copyItemAtURL:pick toURL:[NSURL fileURLWithPath:dst] error:&err]) {
        // 恢复用户原文件
        NSString *backup = [dst stringByAppendingPathExtension:@"user"];
        if ([fm fileExistsAtPath:backup]) [fm moveItemAtPath:backup toPath:dst error:nil];
        printf("(offs) offline kernelcache copy failed: %s\n", err.localizedDescription.UTF8String);
        return [fm fileExistsAtPath:dst];
    }
    printf("(offs) using bundled kernelcache (%s)\n", pick.lastPathComponent.UTF8String);
    return YES;
}

+ (void)setLogBlock:(DarkswordLogBlock)block {
    gLogBlock = block;
    ds_set_log_callback(block ? bridge_log_trampoline : NULL);
    sbx_setlogcallback(block ? bridge_log_trampoline : NULL);
}

+ (void)setProgressBlock:(DarkswordProgressBlock)block {
    gProgressBlock = block;
    ds_set_progress_callback(block ? bridge_progress_trampoline : NULL);
}

+ (NSInteger)attemptHybrid {
    if (getuid() == 0) {
        return 10; // 已经是 root，无需混合模式
    }
    if (ds_is_ready()) {
        // 本次会话已跑过 exploit：只需（重新）解除沙盒
        uint64_t selfProc = ds_get_our_proc();
        if (selfProc == 0) return -3;
        return sbx_escape(selfProc) == 0 ? 0 : -4;
    }

    // 1) 基础偏移（inpcb / socket / protosw，按版本硬编码；
    //    版本门槛 16.0-26.0.x 已由 Swift 层保证，否则上游会直接 exit）
    init_offsets();
    offsets_init();

    // 2) 内核缓存：优先 App 内置/用户导入（Documents/kernelcache），
    //    都没有才联网下载；之后 XPF 解析出 kernproc / allproc 等偏移
    BOOL offline = [self provideOfflineKernelcache];
    if (!dlkcache()) {
        // 解析失败：可能是旧版本联网失败留下的残缺/不匹配缓存挡住了内置资源，
        // 用内置缓存强制覆盖后重试一次；重试仍失败则恢复用户原文件并报错
        if ([self provideOfflineKernelcacheWithForce:YES] && dlkcache()) {
            NSString *dst = [self kernelcachePath];
            NSString *backup = [dst stringByAppendingPathExtension:@"user"];
            [[NSFileManager defaultManager] removeItemAtPath:backup error:nil]; // 清理备份
        } else {
            // 恢复用户导入的缓存（保留现场供排查）
            NSString *dst = [self kernelcachePath];
            NSString *backup = [dst stringByAppendingPathExtension:@"user"];
            NSFileManager *fm = [NSFileManager defaultManager];
            if (![fm fileExistsAtPath:dst] && [fm fileExistsAtPath:backup]) {
                [fm moveItemAtPath:backup toPath:dst error:nil];
            }
            return offline ? -5 : -1;
        }
    }

    // 3) DarkSword 内核利用：ICMPv6 PCB 竞态 → 内核读写原语 + self proc
    int r = ds_run();
    if (r != 0 || !ds_is_ready()) {
        return -2;
    }

    uint64_t selfProc = ds_get_our_proc();
    if (selfProc == 0) {
        return -3;
    }

    // 4) 解除本进程沙盒（带验证）→ 混合模式（无沙盒 + mobile 身份）
    return sbx_escape(selfProc) == 0 ? 0 : -4;
}

+ (NSInteger)elevateToRoot {
    if (getuid() == 0) return 0;
    if (!ds_is_ready()) return -1;
    return sbx_elevate() == 0 ? 0 : -1;
}

@end

// MARK: - App 砸壳

static DarkswordLogBlock gDumpLogBlock = nil;
static DarkswordProgressBlock gDumpProgressBlock = nil;

static void bridge_dump_log_trampoline(const char *message) {
    DarkswordLogBlock block = gDumpLogBlock;
    if (block && message) {
        block([NSString stringWithUTF8String:message]);
    }
}

static void bridge_dump_progress_trampoline(double progress) {
    DarkswordProgressBlock block = gDumpProgressBlock;
    if (block) {
        block(progress);
    }
}

@implementation DarkswordBridge (Dump)

+ (BOOL)isDumpReady {
    // 混合模式（无沙盒 mobile）或 root 均可：需要内核原语 + 能写输出目录
    if (!ds_is_ready()) return NO;
    if (getuid() == 0) return YES;
    return access("/var/mobile/Documents", W_OK) == 0;
}

+ (BOOL)isEncryptedBinary:(NSString *)binaryPath {
    return is_encrypted_path(binaryPath.UTF8String) == 1;
}

+ (int)pidOfProcess:(NSString *)processName {
    return find_process_pid(processName.UTF8String);
}

+ (int)launchApp:(NSString *)bundleID {
    return launch_app(bundleID.UTF8String);
}

+ (int)dumpBinary:(NSString *)binaryPath
      processName:(NSString *)processName
       outputPath:(NSString *)outputPath {
    return decrypt_binary(binaryPath.UTF8String, processName.UTF8String, outputPath.UTF8String);
}

+ (void)setDumpLogBlock:(DarkswordLogBlock)block {
    gDumpLogBlock = block;
    set_log_callback(block ? bridge_dump_log_trampoline : NULL);
}

+ (void)setDumpProgressBlock:(DarkswordProgressBlock)block {
    gDumpProgressBlock = block;
    set_progress_callback(block ? bridge_dump_progress_trampoline : NULL);
}

@end
