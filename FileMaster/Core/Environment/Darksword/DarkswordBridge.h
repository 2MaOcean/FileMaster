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

/// 完整提权链：offsets → kernelcache → exploit → 越沙盒 → 提权为 root。
/// 必须在后台线程调用；调用前应确认设备兼容（版本 / A19+MIE / 无调试器）。
/// 返回码：
///   10  已经是 root，无需重复提权
///    0  完全成功（uid 0 + 沙盒解除）
///    2  内核读写 + 越沙盒成功，但提权为 root 未完成
///    3  内核读写成功，提权链未走通
///   -1  内核缓存下载 / 解析失败（需要网络）
///   -2  exploit 本体失败
///   -3  未能定位自身 proc
+ (NSInteger)attempt;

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
