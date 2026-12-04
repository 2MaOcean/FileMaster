//
//  DarkswordBridge.h
//  FileMaster
//
//  lara kexploit 层（AGPL-3.0，rooootdev/lara）与 Swift 的桥接。
//  仅在设置页「Darksword 提权」确认后调用，只影响本进程。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 日志回调（任意线程回调，实现方自行切主线程）
typedef void (^DarkswordLogBlock)(NSString *message);
/// 进度回调 0.0 - 1.0
typedef void (^DarkswordProgressBlock)(double progress);

@interface DarkswordBridge : NSObject

+ (void)setLogBlock:(nullable DarkswordLogBlock)block;
+ (void)setProgressBlock:(nullable DarkswordProgressBlock)block;

/// 第一段（混合模式）：offsets → kernelcache → exploit → 越沙盒。
/// 成功后本进程无沙盒限制（保持 mobile 身份），用户域全盘读写。
/// 内核缓存来源优先级：Documents/kernelcache（导入/内置拷贝）→ 联网下载。
/// 返回码：
///   10  已处于无沙盒/root 环境，无需重复
///    0  混合模式就绪（内核读写 + 沙盒解除）
///   -1  内核缓存下载 / 解析失败（需要网络）
///   -2  exploit 本体失败
///   -3  未能定位自身 proc
///   -4  沙盒解除失败（内核读写仍可用）
///   -5  内置内核缓存解析失败（与当前设备/系统不匹配）
+ (NSInteger)attemptHybrid;

/// Documents/kernelcache 是否已存在（导入/内置拷贝/历史下载）
+ (BOOL)hasKernelcacheFile;

/// 内核缓存注入（失败时可用内置资源强制覆盖重试）
+ (BOOL)provideOfflineKernelcache;
+ (BOOL)provideOfflineKernelcacheWithForce:(BOOL)force;

/// 第二段（可选）：换用 launchd ucred 提权为 root（需先 attemptHybrid 成功）。
/// 返回码：0 成功；-1 失败。
+ (NSInteger)elevateToRoot;

/// 设备兼容性（iOS 16.0-26.0.x，非 A19/M5，无调试器）由 Swift 层判断后才会调用 attempt。

// MARK: - App 砸壳（decrypt.m，需要本次会话已完成提权且内核原语存活）

/// 内核读写原语是否可用（且已提权为 root）
+ (BOOL)isDumpReady;

/// 二进制是否带 FairPlay 加密（cryptid）
+ (BOOL)isEncryptedBinary:(NSString *)binaryPath;

/// 按可执行文件名查找目标进程 pid（内核 proc 表）
+ (int)pidOfProcess:(NSString *)processName;

/// 用 LSApplicationWorkspace 拉起目标 App
+ (int)launchApp:(NSString *)bundleID;

/// 从目标进程内存转储解密后的二进制（阻塞，须后台线程）
+ (int)dumpBinary:(NSString *)binaryPath
      processName:(NSString *)processName
       outputPath:(NSString *)outputPath;

/// 砸壳日志/进度回调（decrypt 层独立于 exploit 层的回调）
+ (void)setDumpLogBlock:(nullable DarkswordLogBlock)block;
+ (void)setDumpProgressBlock:(nullable DarkswordProgressBlock)block;

@end

NS_ASSUME_NONNULL_END
