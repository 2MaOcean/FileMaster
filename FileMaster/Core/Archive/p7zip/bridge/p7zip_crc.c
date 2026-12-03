/* C 版 CRC 表初始化（绕开 C++ 侧 RINOK 宏冲突） */
#include "../C/7zCrc.h"
void fm_crc_init(void) { CrcGenerateTable(); }
