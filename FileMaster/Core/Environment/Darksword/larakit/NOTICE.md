# larakit — vendored from rooootdev/lara

本目录源码（darksword.m/.h、offsets.m/.h、utils.m/.h、persistence.h、
pe/sbx.m/.h、pe/xpaci.h、pe/vnode.h）vendor 自：
https://github.com/rooootdev/lara （AGPL-3.0，Copyright (c) lara contributors）

- DarkSword 漏洞利用原始来源：https://github.com/htimesnine/DarkSword-RCE（泄露），
  opa334/darksword-kexploit 为其公开重实现。
- lib/libxpf.dylib — XPF by Lars Fröder (opa334)，MIT（见 licenses/LICENSE_XPF.md）
- lib/libgrabkernel2.dylib — licenses/LICENSE_libgrabkernel2.md
- licenses/LICENSE_ChOma.md — ChOma 头文件随 lara 附带

依 AGPL-3.0 要求，包含上述代码的本项目衍生分发需遵循 AGPL-3.0 并保留本声明。
集成编排层（DarkswordBridge / DarkswordService / 设置页 UI）为 FileMaster 原创。

- xpf.h 的依赖闭包（Fat/Util/PatchFinder/arm64/MachO/MemoryStream/FileStream/
  Host/MachOByteOrder/MachOLoadCommand/DyldSharedCache/dyld_cache_format/
  fixup-chains/CachePatching/CSBlob/CodeDirectory.h）vendor 自 lara 附带的
  ChOma 头文件（licenses/LICENSE_ChOma.md），实现已在 libxpf.dylib 内。
- decrypt.m/.h（App 解密/砸壳）、TaskRop/vm.m/.h、TaskRop/RemoteCall.h 同样
  vendor 自 rooootdev/lara（AGPL-3.0），RemoteCall 仅使用其头文件类型声明。
