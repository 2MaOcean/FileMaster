//
//  DarkswordBridge.m
//  FileMaster
//
//  集成层：把 lara 的 kexploit 流程串成一次调用。
//  exploit 逻辑全部来自 vendor 的 larakit/（darksword.m / offsets.m / utils.m / sbx.m），
//  本文件只做编排与日志转发，不包含漏洞利用技术本身。
//

#import "DarkswordBridge.h"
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

    // 2) 内核缓存：无缓存则联网下载当前设备的，再用 XPF 解析出
    //    kernproc / allproc / proc_ro / ucred 等偏移并缓存到 UserDefaults
    if (!dlkcache()) {
        return -1;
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
