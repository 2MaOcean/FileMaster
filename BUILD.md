# FileMaster 构建与安装说明

「类 MT 管理器」iOS 文件管理器 · 全功能版 0.2.0

> 架构原则：**App 本体不含任何提权/漏洞利用代码**。全盘读写能力来自安装通道
> （TrollStore 或越狱），App 在运行时自动检测权限级别并适配：
>
> - **Root（越狱）**：Dopamine 等官方越狱工具提供，全盘读写 + chown
> - **系统级（TrollStore）**：免越狱，entitlements 生效，读写系统/用户目录
> - **沙盒（普通侧载）**：只能管理本 App 容器内文件，功能完整但范围受限

## 一、功能清单（0.2.0 全功能版）

**文件**
- 浏览：列表、面包屑导航、排序、隐藏文件开关、下拉刷新
- 操作：新建/重命名/删除/复制/剪切/粘贴、多选批量、递归搜索（防抖，限 500 条）
- 压缩/解压：ZIP（ZIPFoundation）；tar / tar.gz（自实现，GNU 长名 + PAX path，路径穿越防护）
- 属性：大小/时间/所有者/权限，chmod；root 下 chown
- 预览：图片（含 EXIF 面板）/ 音视频 / PDF

**编辑器**
- 文本/plist：UTF-8，二进制 plist 转 XML 展示（保存保持合法），8 MB 上限
- Hex：**可编辑**——改字节、hex/文本查找（回绕）、偏移跳转、保存写回，16 MB 上限
- 文件比较：文本行 diff（增删改着色）+ 二进制首个差异定位

**IPA 工具箱（对应 MT 的 APK 编辑）**
- 解包 ipa → 浏览/修改 Info.plist、替换资源 → **重打包 ipa**（硬链接零拷贝）
- App 摘要：图标/Bundle ID/版本/体积；entitlements 从代码签名 blob 提取（XML slot）
- Mach-O 查看器：Fat/架构、Segments/Sections、链接动态库、UUID、最低系统
- ldid 检测（越狱环境重签）

**工具**
- 应用管理：扫描用户/系统应用（越狱/TS），**提取 IPA**、打开所在目录
- 局域网共享：HTTP 服务器（浏览器浏览/下载/上传），路径越界防护
- 命令执行器：sh -c（posix_spawn 管道版），越狱/TS 环境可用
- 收藏（左滑删除）、最近打开

## 二、工程结构

```
FileMaster/
├── project.yml                  # XcodeGen 工程定义（含 ZIPFoundation SPM 依赖）
├── FileMaster.entitlements      # TrollStore 通道 entitlements（常规签名不生效）
├── FileMaster/
│   ├── App/                     # 入口、全局状态
│   ├── Core/
│   │   ├── Environment/         # PrivilegeLevel 权限检测
│   │   ├── FileSystem/          # 浏览模型 / 文件操作
│   │   └── Archive/             # Gzip + Tar 自实现、ArchiveService
│   └── UI/                      # 浏览器 / 编辑器 / Hex / 预览 / 属性 / 收藏设置
└── .github/workflows/build.yml  # GitHub Actions 自动出 ipa
```

## 三、方式 A：GitHub Actions 打包（无需 Mac）

1. 把本目录推到 GitHub 仓库（公开仓库有免费 macOS runner 时长）
2. Actions → Build IPA → Run workflow（push 到 main 也会自动跑）
3. 构建完成后在该次运行页下载 artifact `FileMaster-ipa`，得到 `FileMaster.ipa`

流程：xcodegen 生成工程 → xcodebuild 无签名构建 → ldid 伪签并嵌入
entitlements → 打包 Payload → 上传 artifact。

## 四、方式 B：本地 Mac 构建

```bash
brew install xcodegen ldid
cd FileMaster
xcodegen generate
xcodebuild -project FileMaster.xcodeproj -scheme FileMaster \
  -configuration Release -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
APP=build/Build/Products/Release-iphoneos/FileMaster.app
ldid -S"$(pwd)/FileMaster.entitlements" "$APP/FileMaster"
mkdir Payload && cp -R "$APP" Payload/ && zip -qry FileMaster.ipa Payload
```

## 五、安装通道

| 通道 | 做法 | 权限效果 |
|------|------|----------|
| TrollStore | iOS 14.0–16.6.1 / 17.0 设备，把 ipa 给 TrollStore 安装（改后缀 .tipa 亦可） | entitlements 生效，免越狱全盘读写 |
| 越狱 | 先用官方工具（如 Dopamine）越狱，再在设备上用 Filza 等 安装 ipa | root 全盘读写 + chown |
| 普通侧载 | AltStore/Sideloadly 等常规签名安装 | 沙盒模式（App 内「设置」页可见当前级别） |

entitlements 说明：`com.apple.private.security.no-container` 等平台级权限
只有 TrollStore 这类特殊签名通道能植入；常规签名构建即使带文件也不会生效。
App 首页「设置」页显示实际检测到的权限级别。

## 六、已知限制（核心功能版）

- tar.gz 解压采用整包读入内存，不建议超过 512 MB 的归档
- tar 符号链接/设备文件跳过不解（防越界写入）
- Hex 查看器只读，16 MB 上限
- ZIP 加密归档不支持；7z/RAR 不支持
- 沙盒模式下浏览器起始目录为 App Documents

## 七、Darksword 提权模块（0.4.0 新增，可选）

沙盒模式下，设置页提供「Darksword 提权（实验性）」入口：利用公开的
DarkSword 内核漏洞（leak 源 htimesnine/DarkSword-RCE，公开实现
[opa334/darksword-kexploit](https://github.com/opa334/darksword-kexploit)）
建立内核读写，再走 [rooootdev/lara](https://github.com/rooootdev/lara)
的 PE 层解除本进程沙盒（sbx_escape）并提权为 root（sbx_elevate，
借用 launchd ucred，自验 getuid）。

- **兼容性**（与 lara 一致）：iOS 16.0 – 18.7.1、26.0 – 26.0.1；
  排除 A19/M5（iPhone18,*，MIE）；不支持调试器附着的进程。
- **偏移来源**：各版本 inpcb/socket 偏移按区间硬编码；proc/task/ucred/
  沙盒等偏移用 XPF 从当前设备内核缓存解析（首次联网下载，之后缓存）。
- **两段式提权（0.6.0 起）**：
  - 第一段「混合模式」：exploit + 解除本进程沙盒（sbx_escape），保持
    应用（mobile）身份 —— 应用包、数据容器、/var/mobile 等用户域可读**可写**；
  - 第二段「Root（可选）」：换用 launchd ucred（sbx_elevate）获得 uid 0，
    覆盖 root 专属路径；失败自动退回混合模式。
- **范围**：仅作用于本进程；失败自动降级回沙盒模式；不含持久化、
  不改系统分区、不影响其他进程。极端情况可能内核崩溃重启（利用固有风险）。
- **代码位置**：`FileMaster/Core/Environment/Darksword/larakit/`
  （vendor 自 lara，AGPL-3.0，见该目录 NOTICE.md）+ 集成层
  `DarkswordBridge` / `DarkswordService` / 设置页 UI。
- 提权成功后自动解锁：全盘浏览、应用管理（用户/系统 App + 数据容器）、
  root 命令执行器、LAN/压缩/Hex 全盘操作；权限持续到设备重启。

## 八、安全声明

本工程 App 主体默认零提权：沙盒模式是普通侧载下的默认与兜底。
Darksword 模块为**显式可选**，需在设置页手动确认且仅用于本人拥有并
同意操作的设备；请遵守当地法律，勿用于未授权访问他人设备。
