# 自习室 学生/家长端 APP 设计文档

> 版本：v1.0（2026-12-22）
> 目标平台：Android → HarmonyOS NEXT → iOS（按此顺序交付；iOS 先出代码不打包，后续用客户证书出包）
> 决策：方案 A（Flutter 原生单代码库）；离线推送纳入设计；测试阶段先安卓再鸿蒙最后 iOS
> 技术路线来源：**乐议广东库（D:\leyi-gd，github `lek18041197190-a11y/meetling`）已实证沉淀**，本文档全部构建机制直接继承，不做未经验证的创新

---

## 1. 背景与定位

- 学生/家长端目前是 H5（`D:\自习\h5app`，Vue3 + vendor livekit-client 2.13.2），部署于 zixi.lk36524.com/h5。本次为其新增原生 APP（Android/HarmonyOS/iOS 三端），功能对齐 H5 现状
- H5 保留并行运行，APP 首发测试阶段以 APK 直发（介绍站挂载下载，同教师端模式）
- 后端（zixi-server，47.105.58.107）平台无关（HTTP+WS+LiveKit），**API/WS 零改动**；唯一新增为「离线推送」服务模块

## 2. 探查结论汇总（广东库实证清单）

| 项 | 结论 | 证据位置（D:\leyi-gd） |
|---|---|---|
| 鸿蒙 HAP 构建 | **已成功**：flutter_ohos fork 出 `entry-default-signed.hap` | `build_hap_log.txt`、`app/ohos/`（hvigor 工程完整） |
| livekit 鸿蒙适配 | **已有 ohos 适配 fork**：`livekit_client br_3.41_dev`（2.13.0 基线），API 与 hosted 2.12/2.13 对齐（VideoViewFit / Timeouts.subscribe / MediaDevice 4 参构造），**一份业务代码双端编译** | `app/pubspec_overrides_ohos.yaml` L18-27 |
| 双兼容机制 | 单仓库单分支，ohos 构建时**临时挂载** `pubspec_overrides.yaml`，构建完自动还原；标准包永不带 ohos 依赖 | `app/scripts/build.bat`、`app/pubspec.yaml` L121-131 |
| 事故教训 | override 写死进 pubspec 导致安卓包点图标即退、PC ICE 失败（4.0.17+92）；构建脚本已加双重防呆守卫 | `build.bat` L37-50 |
| ohos 插件全家桶 | CPF-Flutter（gitcode）14 项适配插件，tag/ref 锁定，2026-12-13 鹤壁项目实测存在 | `app/pubspec_overrides_ohos.yaml` |
| ohos 通知 | flutter_local_notifications 适配 fork 的 Dart API 引用 `TargetPlatform.ohos`（标准框架编不过）→ **直连 MethodChannel wire 协议**（与 Android/iOS 同通道 `dexterous.com/flutter/local_notifications`），完整协议对照已文档化 | `app/lib/core/notification/ohos_notification_channel.dart` |
| ohos 权限 | module.json5 声明 INTERNET/MICROPHONE/CAMERA + reason 文案 | `app/ohos/entry/src/main/module.json5` |
| ohos 工程参数 | compatibleSdkVersion 5.0.5(17)、targetSdkVersion 26.0.0、runtimeOS HarmonyOS、调试签名材料自动生成于 `C:\Users\Administrator\.ohos\config\` | `app/ohos/build-profile.json5` |
| iOS 路线 | Codemagic mac_mini_m2 **编译探底**（无签名）：标准依赖 + pub get 3 重试 + 两段式构建绕开 Xcode 27 泛型 destination 缺陷；本地 Mac 用 `scripts/ios_probe.sh` | `codemagic.yaml`、`scripts/ios_probe.sh` |
| 角标三端统一 | `flutter_app_badger`（CPF-Flutter fork 保留原平台实现，Android/iOS/ohos 统一） | `app/pubspec.yaml` L89-95 |
| 离线推送方案 | 华为 Push Kit + APNs + 安卓厂商通道自接，**全免费**；不用极光/个推/TPNS（按 DAU 收费）；安卓厂商通道需企业资质逐家申请（3 天~2 周/家） | `类微信IM-App技术方案.md` §5.4 |
| 华为账号 | 企业认证/证书/Profile/定向发布/App 备案**全程 0 元**，流程文档现成 | `docs/华为开发者账号申请指引.md` |
| x86_64 模拟器 | `build.bat ohos-debug` 出 debug hap（含 x86_64 engine）；release hap 仅 arm64，勿发 debug 包 | `build.bat` L90-113 |
| Windows 陈旧 DLL | harmony-era 插件 DLL 残留导致 PC「媒体服务未连接」→ Windows 构建前强制清 `build\windows\x64\plugins` | `build.bat` L53-60 |

## 3. 环境基线（本机已核验）

| 项 | 值 | 状态 |
|---|---|---|
| 标准 Flutter | `C:\dev\flutter` = 3.44.9（user-branch） | ✅ |
| 鸿蒙 Flutter | `C:\dev\flutter_ohos` = 3.41.9+ohos-1.0.2（gitcode CPF-Flutter/flutter_flutter） | ✅ |
| Android SDK | `D:\a\GO\GO\android-sdk` | ✅（adb 存在） |
| ohos 调试签名 | 首次 hap 构建自动生成于 `C:\Users\Administrator\.ohos\config\` | ✅（leyi-gd 已生成过） |
| iOS 构建 | 本机 Windows 无法出 ipa → Codemagic 云端（mac_mini_m2）；正式签名等客户证书 | 计划内 |

> ⚠️ 隐患同步：`D:\自习\app\android\local.properties` 的 `flutter.sdk` 残留指向 `flutter_ohos`。教师端下次出 APK 前必须改回 `C:\dev\flutter`，否则正是 build.bat 守卫拦截的「APK 缺 MainActivity 即闪退」事故。本工程从 M0 起就用 build.bat 守卫杜绝此类漂移。

## 4. 工程与命名规划

| 项 | 值 | 说明 |
|---|---|---|
| 仓库路径 | `D:\zixi-student` | **全 ASCII**（中文路径会导致 flutter_assemble 乱码，教师端踩过；新仓库根就放 ASCII 路径，免除 robocopy 同步构建区环节） |
| 仓库布局 | `app\`（Flutter 工程）+ `scripts\` + `docs\` | 镜像 leyi-gd 结构 |
| Git 远程 | `https://github.com/lek18041197190-a11y/zixi-student.git` | 独立仓库，单分支 `main` |
| Flutter 工程名 | `zixi_student_app` | pubspec name |
| Android applicationId / namespace | `com.zixi.student` | 与教师端 `com.bank.meeting.meeting_im_app` 区分 |
| iOS bundle id | `com.zixi.student` | 占位；客户证书阶段按证书前缀调整 |
| 鸿蒙 bundleName | `com.zixi.student` | AGC 创建应用时必须与此一致 |
| 应用显示名 | 「行知数学」 | 已确认（2026-12-22），安卓/鸿蒙/iOS 三端一致 |
| 版本线 | `1.0.0+1` 起步 | 独立于教师端 4.x 版本线 |

## 5. 总体架构

```
D:\zixi-student\                     ← 单仓库单分支（勿开 harmony 分支，避免合并冲突）
├── app\                             ← Flutter 工程（一份 Dart 代码）
│   ├── lib\                         ← 业务代码全端共享
│   ├── android\ ios\ ohos\ windows\ ← 各端壳工程
│   ├── pubspec.yaml                 ← 标准依赖集（Android/iOS/Windows）
│   └── pubspec_overrides_ohos.yaml  ← 鸿蒙依赖集（仅构建时挂载，严禁改名常驻）
├── scripts\build.bat                ← 统一构建入口 android|windows|ohos|ohos-debug
└── docs\                            ← 本文档等
```

- **双 SDK 分工**：Android/iOS/Windows 用 `C:\dev\flutter`（3.44.9）；ohos 用 `C:\dev\flutter_ohos`（3.41.9+ohos-1.0.2）
- **运行时平台判断**：共享代码一律用 `Platform.operatingSystem == 'ohos'`（flutter_ohos 框架特有返回值）做运行时守卫；**严禁**在共享代码 import 任何引用 `TargetPlatform.ohos` 的包（编译期炸标准端）
- **API 基线**：hosted `livekit_client 2.12.0` + `flutter_webrtc 1.6.0`（与教师端 D:\自习\app 4.0.30 完全一致，业务代码搬运零适配）；ohos 构建时由 fork `br_3.41_dev` 等价替换

## 6. 依赖清单与双兼容机制

### 6.1 标准 pubspec.yaml（按学生端功能裁剪，比教师端少 9 项）

保留（学生端实际需要）：

| 包 | 版本 | 用途 |
|---|---|---|
| flutter_riverpod | ^3.0.0 | 状态管理（与教师端一致） |
| go_router | ^17.0.0 | 路由 |
| dio / web_socket_channel | ^5.3.0 / ^3.0.0 | HTTP + WS |
| shared_preferences | ^2.3.0 | 登录态存储 |
| sqflite + sqflite_common_ffi + sqlite3_flutter_libs | 同教师端 | IM 消息缓存（Windows 开发调试需 FFI） |
| **livekit_client** | **2.12.0（精确锁版）** | 音视频核心 |
| **flutter_webrtc** | **1.6.0（精确锁版）** | livekit 固定配套 |
| permission_handler | ^11.3.0 | 麦克风/摄像头运行时权限 |
| cached_network_image | ^3.3.0 | 头像/图片 |
| image_picker | ^1.0.4 | 聊天发图片 |
| file_picker | ^8.0.0 | 聊天发文件（学生端单聊支持文件） |
| flutter_local_notifications | ^19.1.6 | 本地通知（L1 推送层） |
| **flutter_app_badger**（gitcode fork） | 1.5.0-ohos-1.0.0 | 角标三端统一（照抄 leyi-gd 主 pubspec 写法） |
| audioplayers | 6.1.0 | 提示音 |
| package_info_plus / path_provider / open_file | 同教师端 | APK 应用内升级（安卓分发用） |

裁剪（教师端有、学生端无用，同时缩小鸿蒙适配面）：media_kit 全家桶（无 HLS 回放）、qr_flutter（无二维码）、crypto（无锁屏）、archive（无 Windows 更新）、window_manager/screen_retriever/desktop_multi_window/system_tray/screenshot（无桌面发布形态；windows 目标仅作开发调试载体）。

### 6.2 pubspec_overrides_ohos.yaml（鸿蒙依赖集，直接抄 leyi-gd 已验证清单）

```yaml
dependency_overrides:
  livekit_client:
    git: { url: https://gitcode.com/CPF-Flutter/fluttertpc_livekit_client.git, ref: br_3.41_dev }
  flutter_webrtc:
    git: { url: https://gitcode.com/CPF-Flutter/fluttertpc_flutter_webrtc.git, ref: br_3.41_dev }
  dart_webrtc: 1.2.0        # livekit fork 要 ^1.8.0 与 webrtc fork 1.2.0 冲突，仅 web 条件导入引用，固定 1.2.0 求解
  audioplayers / audioplayers_ohos: gitcode flutter_audioplayers @ 6.1.0-ohos-1.0.0-beta.1（两包必须同 TAG 显式 override）
  flutter_local_notifications: gitcode fluttertpc_flutter_local_notifications @ 19.5.0-ohos-1.0.0
  permission_handler: gitcode flutter_permission_handler @ 11.3.1-ohos-1.0.0-beta.1
  sqflite: gitcode flutter_sqflite @ 2.4.2-ohos-1.0.1
  shared_preferences: gitcode flutter_packages @ shared_preferences-v2.5.5-ohos-1.0.0
  path_provider: gitcode flutter_packages @ br_path_provider-v2.1.5_ohos
  image_picker: gitcode flutter_packages @ image_picker-v1.2.3-ohos-1.0.0
  package_info_plus: gitcode flutter_plus_plugins（master 分支，OH 实际 4.2.0）
  # 学生端已裁剪 media_kit/file_picker → 相应 ohos 适配项不再需要
  # open_file 不 override（leyi-gd 结论：适配版无接线收益，调用点有 Platform.isAndroid 守卫）
```

> 纪律：**本文件不得改名常驻工作区**；标准构建前脚本会检查 `pubspec_overrides.yaml` 不存在。教师端/leyi-gd 两次事故（4.0.17+92、陈旧 DLL）均已由此机制根治。

## 7. 构建管线（scripts\build.bat，从 leyi-gd 移植）

```bat
scripts\build.bat android|windows|ohos|ohos-debug
```

要点（全部照抄 leyi-gd 已验证实现）：

1. `STD_FLUTTER=C:\dev\flutter`、`OHOS_FLUTTER=C:\dev\flutter_ohos`；所有 flutter.bat 调用必须 `call`（否则控制流一去不返）
2. **标准目标前置守卫**：① `pubspec_overrides.yaml` 存在即报错退出；② `android\local.properties` 的 `flutter.sdk` 指向 flutter_ohos 即报错退出
3. **ohos 流程**：复制 overrides → 备份 pubspec.lock → flutter_ohos pub get → `build hap --release` → 恢复 overrides 与 lock；`ohos-debug` 加 `--target-platform ohos-x64`（模拟器）
4. **windows 目标**：构建前删除 `build\windows\x64\plugins`（陈旧插件 DLL 事故守卫）
5. ohos 构建不需要 node_modules 逐个安装：首次生成后 `app\ohos` 目录整体入库（leyi-gd 同款，含 oh_modules/node_modules 的 .gitignore 处理参考其 `app/ohos/.gitignore`）
6. **脚本输出一律 ASCII**：中文输出在 PowerShell 下触发 NativeCommandError 误报 + codepage 乱码（leyi-gd build_hap_log.txt 第一屏即此现象）
7. **版本号同步**：构建脚本将 pubspec 的 version/versionCode 同步写入 ohos `AppScope\app.json5`（leyi-gd 4.0.16→4.0.21 靠此对齐）

产物路径：
- Android：`app\build\app\outputs\flutter-apk\app-release.apk`
- ohos：`app\build\ohos\hap\entry-default-signed.hap`（release 仅 arm64）

## 8. 鸿蒙工程设计

### 8.1 工程生成与配置

1. `C:\dev\flutter_ohos\bin\flutter.bat create --platforms=ohos .`（在 app\ 下生成 ohos 壳工程）
2. `app\ohos\build-profile.json5` 关键参数（照 leyi-gd）：`runtimeOS: "HarmonyOS"`、`compatibleSdkVersion: "5.0.5(17)"`、`targetSdkVersion: "26.0.0"`；signingConfigs 用首次构建自动生成的调试材料（测试阶段足够；上架换 AGC 发布证书）
3. `AppScope\app.json5`：`bundleName: "com.zixi.student"`，versionCode/versionName 由构建脚本同步 pubspec 版本

### 8.2 权限声明（module.json5）

```json5
"requestPermissions": [
  { "name": "ohos.permission.INTERNET" },
  { "name": "ohos.permission.MICROPHONE",
    "reason": "$string:perm_mic_reason",
    "usedScene": { "abilities": ["EntryAbility"], "when": "inuse" } },
  { "name": "ohos.permission.CAMERA",
    "reason": "$string:perm_cam_reason",
    "usedScene": { "abilities": ["EntryAbility"], "when": "inuse" } }
]
```

### 8.3 通知与角标（双兼容关键实现，从 leyi-gd 原样搬运）

- `lib/core/notification/ohos_notification_channel.dart`：直连 MethodChannel（通道 `dexterous.com/flutter/local_notifications`），wire 协议对照（initialize/show/cancel/requestNotificationsPermission/didReceiveNotificationResponse + OhosNotificationDetails 全字段 toMap）已文档化在源码注释中，**整文件照搬**
- `notification_service.dart` init 分支：`Platform.operatingSystem == 'ohos'` → 走直连通道；否则走 flutter_local_notifications 标准初始化
- 角标：flutter_app_badger 三端统一调用，鸿蒙侧由 fork 的 ohos 实现承接
- 离线推送（L2）鸿蒙侧：后续接入华为 Push Kit 时，新增 ArkTS 插件获取 pushToken，走同一注册接口上报（见 §10）

## 9. iOS 工程设计（代码先行，不打包）

- iOS 壳工程随 `flutter create` 生成；**所有 iOS 专属配置仅做到「可编译」级**：Info.plist 声明 NSCameraUsageDescription / NSMicrophoneUsageDescription，不申请证书、不配 Profile
- 编译验证走 Codemagic（仓库推 GitHub 后在 codemagic.io 关联）：`ios-probe` 工作流从 leyi-gd `codemagic.yaml` 移植——mac_mini_m2、pub cache、pub get 3 重试、`flutter build ios --simulator --config-only` + 具体设备 UDID 直调 xcodebuild（绕开 Xcode 27 泛型 destination 缺陷）；**无签名，只验证依赖可编译**
- 客户证书到位后，在同一工作流追加签名段（参照鹤壁项目 feature/ios 的正式流程）：发行证书 + Profile + TestFlight 分发。届时需补：后台音频（VOIP background mode）、PushNotifications 权限、APNs key 配置
- 代码纪律：不引入任何 iOS-only 插件；iOS 差异仅限壳工程配置层

## 10. 离线推送设计（分层落地）

### 10.1 L1：应用内 WS + 本地通知（M1 即用，零资质依赖）

- App 在前台/后台存活期间：WS 长连接接收通知中心事件（后端现有 `notify.*` 推送体系）→ `flutter_local_notifications` 弹本地通知 + flutter_app_badger 更新角标
- 覆盖场景：课程开始前提醒、孩子进出自习室、审核结果、留言回复、未接来电（与 H5 通知中心场景一致）
- Android 后台存活：测试阶段依赖前台服务可暂缓，厂商通道到位后由离线推送接管杀进程场景

### 10.2 L2：离线推送（后端模块 + 客户端 token 注册）

后端（zixi-server 新增 push 模块）：

```
表 device_tokens：user_id, platform(android|ohos|ios), vendor(huawei|xiaomi|oppo|vivo|honor|apns), token, updated_at
接口：POST /zixi/push/register（JWT 鉴权，登录后上报）、POST /zixi/push/unregister
路由逻辑：通知事件触发时 → 用户 WS 在线则跳过（L1 已达）→ 离线则按 device_tokens 平台/厂商路由：
  鸿蒙 → 华为 Push Kit REST（需鸿蒙开发者账号 + AGC 开通推送服务，免费）
  iOS  → APNs REST（客户证书阶段，.p8 key）
  安卓 → 厂商通道 REST（小米/OPPO/vivo/荣耀逐家接入，需企业资质；未接入厂商先降级为不推）
去重/免打扰：同一事件多端去重（取最新活跃端）；夜间免打扰沿用通知中心配置
```

客户端：

- 登录成功后注册 pushToken（抽象接口 `PushService.register()`，Android 首期为空实现待厂商 SDK、ohos 接 Push Kit ArkTS 插件、iOS 接 APNs 插件）
- L2 客户端接入严格按里程碑推进：**M1 只做 L1 + token 注册接口预留**；厂商通道随资质到位逐家接入，不阻塞三端交付

### 10.3 外部资质清单（并行办理，不阻塞开发）

| 事项 | 费用 | 周期 | 阻塞点 |
|---|---|---|---|
| 鸿蒙开发者账号（企业认证） | 0 元 | 1-3 工作日（对公打款+1-2 天） | M2 上架/Push Kit |
| 安卓厂商推送通道 | 0 元 | 3 天~2 周/家 | L2 安卓离线推送 |
| Apple 开发者账号 | 客户自理 | - | M3 出包（客户证书） |
| App 备案 | 0 元（华为通道） | 审核期 | 上架 |
| 软著 | 定向发布可用华为免责函替代 | - | 仅商店上架需要 |

## 11. 客户端模块与页面设计

### 11.1 目录骨架与复用映射（从 D:\自习\app 4.0.30 搬运）

```
lib\
├── core\                      ← 大部分整目录搬运
│   ├── constants\   （api_base 等指向 zixi.lk36524.com 生产，dev 指 10.0.2.2）
│   ├── network\     （dio 封装 + JWT 刷新）
│   ├── storage\     （shared_preferences + sqflite 缓存）
│   ├── notification\（含 ohos_notification_channel 直连协议，整搬）
│   ├── permission\  （麦克风/摄像头请求链）
│   ├── i18n\ router\ theme\ utils\
├── shared\                    ← 通用组件（头像、气泡、图片查看器）
└── features\
    ├── auth\        （登录/改密，改自 features/auth）
    ├── home\        （新写：底部 tab 框架 AppLayout 对应物）
    ├── room\        （核心：自习室大窗，见 11.3）
    ├── schedule\    （课程表+请假，对齐 H5 SchedulePage）
    ├── call\        （1对1呼叫/接听/评分，改自 features/call，学生侧视角）
    ├── stats\       （统计+成就+周报，对齐 H5 StatsPage）
    ├── family\      （家长切换孩子，对齐 H5 FamilyPage）
    ├── mine\        （我的+通知中心+消息）
    └── im\          （聊天渲染层：文字/图片/视频/文件气泡，改自 features/im）
```

LiveKit 内核复用（教师端已真机验证）：房间连接引擎、远端轨道「重算」模式管理（TrackSubscribed/TrackUnpublished/TrackMuted/TrackUnmuted/ParticipantDisconnected 统一重算，杜绝 H5 vendor 2.13.2 的 unpublish 回退坑）、`videoTrackPublications` 是 Map 而非数组的遍历纪律、断线静默重连（重取 token 重建会话≤2 次）、`setSubscribed` 返回值判 Promise 等价防错习惯——这些经验全部沉淀在教师端 Dart 代码里，直接搬运即继承。

### 11.2 页面清单（12 页 ↔ H5 对齐）

| App 页面 | H5 对应 | 复用来源 | 备注 |
|---|---|---|---|
| LoginPage / ChangePasswordPage | 同名 | features/auth 改造 | 学生/家长同一入口，角色由服务端返回 |
| HomePage | AppLayout.vue | 新写 | 底部 tab：自习室/课程表/消息/我的 |
| RoomsPage | RoomsPage.vue | 新写（简单列表） | |
| **RoomPage** | RoomPage.vue（57KB 最重页） | 教师端 zixi_patrol_page 渲染 + meeting 房间引擎重组 | 见 11.3 |
| SchedulePage | SchedulePage.vue | 新写 | 课程表 + 请假申请/列表 |
| TeacherPicker + CallPage | TeacherPicker.vue + CallOverlay.vue | features/call 改造 | 在线老师列表（头像/科目/简介/状态/评分/服务次数/一句话问题）→ 呼叫 → 通话（音/视频/白板观看）→ 挂断 → 星级评分 |
| StatsPage | StatsPage.vue | 新写 | 周区间统计、自习成就徽章（连续打卡/累计时长里程碑）、一对一讲解明细 |
| FamilyPage | FamilyPage.vue | 新写 | 家长多孩子切换，切换后全页数据联动刷新 |
| NotificationCenter | NotificationCenter.vue | 教师端通知中心对应物改造 | 未读角标、已读状态管理 |
| MessagePage | 聊天抽屉/班级群 | features/im 改造 | 单聊（可发言）+ 班级群（只读）+ 未读红点 + 自动已读上报 |

### 11.3 RoomPage（核心页）设计

- **大窗**：老师摄像头 / 屏幕共享（ScreenShare 源优先）/ 白板观看层，三态切换；渲染 `contain` + 纯黑底（对齐 H5 与教师端巡查页约定），家长模式大窗=自己孩子画面（不订阅老师视频流，仅音频+孩子摄像头）
- **本地预览小窗**：悬浮右上，可隐藏；开关摄像头/麦克风与 LiveKit 发布联动
- **举手开麦**：未授权态点击 → `POST /zixi/rooms/:id/hand-raise`（幂等）→ 橙色等待态 → WS `zixi.mic` allowed → 自动开麦 + 状态复位
- **成员名册**：REST 名册 + LiveKit metadata name 解析（fallback 链 rosterMap → metadata → identity），老师/学生/家长区分图标
- **聊天抽屉**：单聊 + 班级群只读，胶囊分段页签
- **重进/刷新自愈**：进房后周期 2s `syncRemoteVideo` 重算 + TrackPublished/ParticipantConnected 补算（覆盖 pub.track 晚到竞态）——Flutter 端用轨道重算模式天然规避 H5 的 null 引用问题
- **白板观看**：监听 DataChannel `wb-state`（开启/关闭 + 3 秒周期重广播，中途进房也能收到）/ `wb-draw`（逐点含压感值 → 线宽动态渲染）/ `wb-clear`；渲染内核改自教师端 WhiteboardCanvas（绘制端 → 播放端）
- 离开房间：主动 leave + teardown（取消周期器、退订阅、清计时锚点）

### 11.4 通话链路（call feature）

- 主叫：TeacherPicker 选老师 → `call.invite`（可选一句话问题）→ 等待/取消
- 被叫：`call.incoming` → 接听/拒绝 → 通话计时锚点 `acceptedAt`（被叫在 `call.accept.ack` 即置位，杜绝 H5 的 00:00 坑）
- 白板：双方均可开（教师端 CallPage 白板逻辑整搬，DataChannel 广播 wb-state/wb-draw/wb-clear）
- 结束：仅真实接通可评分，服务端幂等；语音通话 token 仅 MIC+SCREEN_SHARE 来源（服务端已控），UI 按钮显隐对齐

## 12. 后端配合清单

| 项 | 改动 |
|---|---|
| REST /zixi/* 全量接口 | **零改动**（HTTP+JWT 平台无关） |
| WS 协议（含 zixi.mic/focus_alert/notify.*、call.*、wb-*） | **零改动** |
| 多端登录 | **零改动**（全端踢人已改造：登出/改密/禁用/重置全端下线，正常登录多端共存） |
| LiveKit TURN | **零改动**（TLS + 3478/udp + 5349/tcp 已通外网） |
| **新增** push 模块 | device_tokens 表 + register/unregister 接口 + 通知事件离线路由（见 §10.2） |

## 13. 里程碑与验收标准

| 阶段 | 内容 | 验收标准 |
|---|---|---|
| **M0 骨架** | 仓库建立（D:\zixi-student，全 ASCII）；Flutter 工程 + 四端壳生成；build.bat + pubspec_overrides_ohos 移植；教师端内核模块搬运入位 | `build.bat android` / `windows` 各出一个可安装的骨架包（登录页可跑）；`build.bat ohos` 出签名 hap（骨架页可开）；Codemagic 探底工作流入库 |
| **M1 安卓** | 12 页开发：登录→首页→RoomPage 核心链路（进房/大窗/举手开麦/聊天/白板观看）→ 其余页；L1 推送 + push token 注册接口预留 | APK 真机验收清单：演示班学生账号进房看老师摄像头/共享/白板、举手开麦、单聊班级群、1对1 呼叫接通+评分、请假、成就周报、通知中心红点；断网重连恢复；后台切前台画面恢复 |
| **M2 鸿蒙** | ohos 工程挂载依赖集；鸿蒙通知 MethodChannel + 角标验证；真机适配 | NEXT 真机（或模拟器 ohos-debug）全功能对齐 M1 清单；通知/角标正常；release hap arm64 可安装 |
| **M3 iOS** | 代码保持 iOS 可编译；Codemagic 探底绿 | 探底工作流通过（无签名 .app 产物）；客户证书到位后追加签名工作流出 TestFlight（独立子任务） |
| **推送 L2** | 后端 push 模块 + 鸿蒙 Push Kit + 已获资质厂商通道 | 杀进程场景通知可达（按已接入通道逐项验证） |

节奏：M0→M1 为主线；M2 在 M1 的 RoomPage 稳定后立即并行；M3 探底可随 M0 就绪（每迭代跑一次防回归）。

## 14. 风险清单与纪律

| # | 风险 | 对策（均为 leyi-gd 已验证做法） |
|---|---|---|
| 1 | ohos override 泄漏进标准包（闪退/ICE 失败） | overrides 仅构建时挂载 + build.bat 双守卫 + 标准构建前强制检查 |
| 2 | android\local.properties flutter.sdk 漂移到 flutter_ohos | build.bat 守卫拦截；教师端仓库现存隐患已单独提醒 |
| 3 | livekit fork 版本回退（br_v2.6.0_ohos = 2.1.0，API 不符且 Windows ICE 坏） | overrides 文件注释写死「勿回退」，ref 全部 TAG/分支锁定 |
| 4 | dart_webrtc 版本冲突 | 固定 1.2.0（仅 livekit web 条件导入引用，ohos 不参与编译） |
| 5 | ohos 通知 wire 协议随 fork 升级漂移 | 协议对照已文档化在 OhosNotificationChannel 注释；升级 fork 时按 checklist 核对字段 |
| 6 | Windows 陈旧插件 DLL | windows 构建前强制清 plugins 目录 |
| 7 | pubspec.lock 双态漂移 | ohos 构建备份/还原 lock；标准构建后立即 pub get 刷新 |
| 8 | iOS 探底绿 ≠ 上架交付 | 客户证书阶段补：签名/Profile、后台音频 VOIP、APNs、隐私清单；列入 M3 后置子任务 |
| 9 | 中文路径 | 新仓库全 ASCII；构建命令一律不在中文路径下执行 |
| 10 | 骨架期 demo 与业务页混杂 | M0 只验构建链路不写业务；M1 起按页面清单推进，每页完成后真机冒烟 |

## 15. 打包踩坑排雷清单（源自广东库提交记录，逐条核对 git commit message）

> 广东库的成熟不只靠机制，更是踩出来的。以下 12 条全部来自其提交记录与源码注释，每条给出规避动作与落点阶段；M0 移植时逐条核销。

| # | 坑 | 来源 | 规避动作 | 落点 |
|---|---|---|---|---|
| 1 | ohos override 写死 pubspec.yaml 对全平台生效 + `android\local.properties` 指向 flutter_ohos → 安卓 APK **缺 MainActivity 点图标即退**、PC livekit 降级 2.1.0 **ICE 建连失败**（4.0.17+92 双事故） | `758b172` | overrides 仅构建时临时挂载；build.bat 双守卫（§7 第 2 条） | M0 |
| 2 | 适配 flutter_ohos 时误删 `android/app/build.gradle.kts` 的 **kotlin jvmTarget=17** → 标准构建 Kotlin 回落 JVM 21，与 Java 17 冲突 | `e95485a` | 壳工程生成后立即固定 `jvmTarget = "17"`；build.bat 增加该配置存在性校验 | M0 |
| 3 | flutter_webrtc ohos fork 的 hotfix.1 **预编译 libohos_webrtc.so(1.0.0) 与 d.ts/ets 不匹配**（未导出 PeerConnectionFactory）→ 真机 `createPeerConnection` 必失败、WebRTC 全挂；hotfix.2 才同步 so(1.1.1-rc.3) | `e5fc30a` | fork ref 全部锁定 `br_3.41_dev`（原生 so 与 ets 接口配套），**严禁混搭不同 ref**；真机验收要求 **ROM 5.1.0.120 SP3+** | M2 |
| 4 | hosted livekit 2.12 与 ohos fork br_3.41_dev 的 API 差异（fit 写法 / Timeouts.subscribe / MediaDevice groupId 4 参构造） | `e95485a` | 新写代码一律用 `VideoViewFit`、`Timeouts.subscribe`、`MediaDevice` 4 参构造；教师端搬运代码已对齐，勿降级写法 | M1 全程 |
| 5 | flutter_local_notifications 的 ohos 适配 fork 内部引用 `TargetPlatform.ohos`，标准框架编译必炸 | `e95485a` | 标准端用 hosted 版；鸿蒙通知走 `OhosNotificationChannel` 直连 MethodChannel（整文件搬运，wire 协议见源码注释） | M0/M2 |
| 6 | ohos 时期污染的 **windows 插件 DLL**（connectivity_plus_plugin.dll 由 fork 源码编译返回 String，Dart 7.3.1 期望 List）被 MSBuild 因 symlink 路径未变而**永久复用** → livekit 信令 connect 必失败 | `c46960f` | windows 构建前强制清 `build\windows\x64\plugins`；LiveKit 连接关键路径加 `[DIAG]` 落盘日志（url/token 长度/异常堆栈），照搬其诊断手段 | M0/M1 |
| 7 | 更新器异常后 %TEMP% 互斥锁残留 10 分钟，用户所有重试被「更新进行中」挡掉；下载撞上服务端包重传覆盖拿到**半截 zip** | `ba9d5ba` | M1 实现 APK 应用内升级时三件套齐上：catch 分支回收互斥锁 + 下载完成校验文件大小与服务器登记一致 + 服务端发布改临时名+posix_rename 原子替换 | M1 |
| 8 | ohos x86_64 模拟器缺 libmpv 原生库（学生端已裁 media_kit，此项 N/A）；Flutter **Spacer 无界高度**导致白屏 | `9bdf475` | debug hap 仅模拟器用、release hap 仅 arm64 勿混发；列表/卡片布局避免无界高度 | M2 |
| 9 | 断连看门狗误踢「观看者/纯信令端」导致会话被误结束 | `e5fc30a` | RoomPage 断连判定仅对**曾成功连接 LiveKit 的互动角色**生效；家长受限观看模式（只订阅音频+孩子流）放宽看门狗 | M1 |
| 10 | Kotlin 原生代码不解析 Java 蛇形常量（`Context.NOTIFICATION_SERVICE` 需全限定，编译期不报错运行期炸） | `8e70404` | 新端 Kotlin/Java 代码统一全限定常量写法 | M1 |
| 11 | iOS 探底前置配置遗漏：权限描述 / ATS / 后台音频 / 显示名 / Podfile 平台版本兜底 / Darwin 通知初始化 / 权限引导扩展 | `c3a4679` | 壳工程生成时一次配齐：Info.plist 四项（NSCamera/NSMicrophone/ATS/后台音频）、`Podfile` platform 15.0 兜底、Darwin 通知初始化参数、权限引导 UI 扩展点 | M0/M3 |
| 12 | 构建脚本两条铁律：flutter.bat 调用必须 `call`（否则控制权一去不返）；脚本输出 ASCII（见 §7 第 6 条） | `e95485a` | build.bat 移植时逐行核对 | M0 |

> 注：`docs/code-signing-guide.md` 是 Windows Inno Setup 安装包签名场景（银行内网 CA/商业证书），与移动端无关，学生端不适用；iOS 签名按客户证书另行配置（§9）。

## 16. 决策记录与遗留事项

已确认（2026-12-22）：

- **独立新仓库**，不在自习库建分支。理由：① 全 ASCII 是硬要求，`D:\自习` 本身是中文路径，仓库必须落在 `D:\zixi-student`，届时必然是独立工作区；② 学生端 1.x 独立版本线与教师端 4.x 迭代节奏完全不同，合库分支会长期互相牵制（广东库 meetling 也是同样选择：独立库独立演进）；③ Codemagic（iOS 探底）按仓库绑定工作流，独立库配置干净；④ 双依赖集挂载/还原机制要求仓库以 Flutter 工程为主体，合库易误操作教师端工作区
- Android applicationId / 鸿蒙 bundleName / iOS bundle id：`com.zixi.student`
- 应用显示名：**行知数学**

遗留事项（按默认执行，可随时调整）：

| # | 事项 | 默认 |
|---|---|---|
| 1 | 安卓厂商推送通道范围（小米/OPPO/vivo/荣耀/华为） | 4 家先行，华为 APK 区后续 |
| 2 | Windows 目标保留与否 | 保留（仅开发调试，不发布） |
| 3 | 应用图标 | 占位图标起步，正式图标后补 |

> 建仓操作：GitHub 侧需新建空仓库 `lek18041197190-a11y/zixi-student`（本机 gh CLI 未登录；可用网页创建，或 `gh auth login` 后由脚本创建），随后本地 `git init + 首次提交 + push`。
