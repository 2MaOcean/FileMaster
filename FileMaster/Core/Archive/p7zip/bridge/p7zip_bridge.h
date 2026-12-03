// p7zip_bridge.h — Swift 桥接的 C 接口
// 提取 7z / RAR4 / RAR5 归档到目标目录（自动识别格式）
#ifndef P7ZIP_BRIDGE_H
#define P7ZIP_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 解压整个归档到 outDir（目录需已存在）。
/// 返回 0 成功；否则返回错误码，errMsg 填充 UTF-8 错误信息。
int fm_arc_extract(const char *archivePath, const char *outDir,
                   char *errMsg, int errLen);

/// 列出归档条目数（用于快速校验可读性）
int fm_arc_count(const char *archivePath, char *errMsg, int errLen);

#ifdef __cplusplus
}
#endif

#endif

#ifdef __cplusplus
extern "C" {
#endif

/// 7z 压缩：paths 为文件/目录（目录递归），count 个；输出 outPath
int fm_arc_compress(const char *const *paths, int count, const char *outPath,
                    char *errMsg, int errLen);

#ifdef __cplusplus
}
#endif
