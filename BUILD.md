# FileMaster 构建与安装说明

「类 MT 管理器」iOS 文件管理器 · 核心功能版 0.1.0

> 架构原则：**App 本体不含任何提权/漏洞利用代码**。全盘读写能力来自安装通道
> （TrollStore 或越狱），App 在运行时自动检测权限级别并适配：
>
> - **Root（越狱）**：Dopamine 等官方越狱工具提供，全盘读写 + chown
> - **系统级（TrollStore）**：免越狱，entitlements 生效，读写系统/用户目录
> - **沙盒（普通侧载）**：只能管理本 App 容器内文件，功能完整但范围受限

## 一、功能清单（核心功能版）

- 文件浏览：列表、面包屑导航、排序（名称/大小/时间）、隐藏文件开关、下拉刷新
- 常规操作：新建文件/文件夹、重命名、删除、复制、剪切、粘贴、多选批量操作
- 文本/plist 编辑器：UTF-8，二进制 plist 自动转 XML 展示（保存保持合法 plist），8 MB 上限
- Hex 查看器：只读，偏移+HEX+ASCII 三列，16 MB 上限（超出只读前段）
- 压缩/解压：ZIP（ZIPFoundation）；tar / tar.gz（自实现，含 GNU 长名与 PAX path 支持，带路径穿越防护）
- 递归搜索（当前目录，防抖，限 500 条）
- 属性面板：路径/大小/时间/所有者/权限，chmod；root 下可 chown
- 媒体预览：图片 / 音视频（AVPlayer）/ PDF（PDFKit）
- 收藏、最近打开（各 50 / 20 条上限）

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

## 七、安全声明

本工程不含、也不计划加入任何漏洞利用/提权代码。若你的设备无法通过
TrollStore 或官方越狱工具获得权限，本 App 会以受限沙盒模式运行——这是
iOS 平台的合规边界，不是工程缺陷。
