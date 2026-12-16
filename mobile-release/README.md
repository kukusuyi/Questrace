# 一键构建并安装移动端 Release

在 macOS 的 Finder 中打开仓库的 **`mobile-release/`** 文件夹，双击其中的 **`build-mobile-release.command`**。脚本会发现全部已授权、已连接的 Android 手机／平板、iPhone／iPad 真机，在电脑上构建 Release，再逐台安装。有线和已配对的无线设备共用此入口，无需 SSH。

双击入口、构建脚本、配置示例、测试和本说明统一放在此文件夹中。此文件夹依赖上一级仓库中的 `mobile/flutter_app/`，请保持它在仓库中的位置。下文终端命令均在仓库根目录执行。

脚本跳过桌面、浏览器与模拟器。每台设备分别记录安装结果，一台失败后继续处理其他设备；有任何失败时最终退出码为非零。成功后直接从设备桌面打开应用，不需要保持 Flutter 调试会话。

## 首次准备

- 本机安装 Node.js 22+、项目要求的 Flutter，以及对应平台的构建工具。Mac 双击入口支持 Homebrew PATH 与 nvm 的默认 Node 版本。非默认安装位置可在终端通过 `FLUTTER_BINARY`、`ADB_BINARY` 指定可执行文件的绝对路径。
- Android：准备 Android SDK、JDK，接受 SDK licenses，在设备上启用 USB／无线调试并授权此电脑。
- iPhone／iPad：准备 Xcode、CocoaPods，在 Xcode 的 **Settings → Accounts** 登录 Apple ID。打开 `mobile/flutter_app/ios/Runner.xcworkspace`，为 Runner 选择 **Personal Team** 和自动签名，完成首次真机签名。设备需要信任电脑、启用开发者模式并保持解锁。

如果 Finder 提示没有执行权限，在仓库目录运行 `chmod +x mobile-release/build-mobile-release.command`。双击后终端会显示进度，结束后按回车关闭。

## iPhone／iPad 的 7 日 Release

Release 指 Flutter 的优化构建模式；7 日指 Apple 开发描述文件的有效期。脚本使用 **Release 配置 + Apple Development 签名**，不执行 App Store／TestFlight 发布。

Apple 的 Personal Team 描述文件从签发起 7 天到期，不能由脚本自行延长。脚本会在安装前检查实际签发／到期日期、开发签名权限以及目标设备 UDID；过期、有效期超过 7 天或不包含目标设备时拒绝安装。复用已有描述文件时，剩余时间可能少于 7 天，脚本会显示实际到期时间并写入汇总。需要更新签名时，在 Xcode 更新描述文件后重新双击构建。

脚本优先使用本地配置的 `iosTeamId`，其次读取工程的唯一团队，最后尝试从钥匙串中唯一的 Apple Development 证书推断。多个团队时请显式配置个人团队。若应用标识已被其他团队占用，可用本地 `iosBundleId` 指定唯一标识；这会形成另一个应用，无法沿用旧标识下的本地数据。配置通过命令参数传给 Xcode，无需修改工程的团队或 Bundle Identifier。

官方说明：[Apple 个人开发者账号与 7 日有效期](https://developer.apple.com/help/account/basics/about-your-developer-account/)、[Flutter iOS 构建](https://docs.flutter.dev/deployment/ios)。

## 已配对的无线设备

**Android 手机／平板**：在系统“无线调试”中完成一次配对：

```sh
adb pair 192.168.1.20:配对端口
# 根据提示输入设备上的配对码；配对端口和连接端口通常不同。
adb connect 192.168.1.20:连接端口
```

配对后，已连接设备会被自动发现。也可把已配对设备的 `IP:连接端口` 放入 `androidWirelessEndpoints`，每次运行前尝试重连。脚本不会自动配对、开启 TCP 调试或扫描网络；设备重启／网络变化后连接端口可能改变，需更新配置。`adb` 不在 PATH 时可用 Android SDK 的 `platform-tools/adb`。

**iPhone／iPad**：先通过 USB 在 Xcode 的 **Window → Devices and Simulators** 完成配对，启用 **Connect via network**。之后让电脑与设备处于可互通的网络，保持设备解锁；Flutter 能发现的无线真机会进入相同构建流程。无线安装依赖 Xcode／CoreDevice 连接，脚本无法绕过设备信任或网络限制。

官方说明：[Android ADB 无线配对](https://developer.android.com/tools/adb)。

## 可选本地配置

无需配置文件即可构建所有已连接真机。需要固定团队、指定设备或重连无线 Android 时，将本文件夹中的 `mobile-release.example.json` 复制为 **`mobile-release.local.json`**，例如：

```json
{
  "platform": "all",
  "deviceIds": [],
  "deviceTimeout": 30,
  "iosTeamId": "ABCDE12345",
  "iosBundleId": "com.yourname.questrace",
  "androidWirelessEndpoints": ["192.168.1.20:37123"]
}
```

请替换示例值，删除不需要的可选项。`deviceIds` 为空表示全部已连接的受支持真机；非空时只安装指定设备，指定设备缺失会报错。`platform` 可为 `all`、`android` 或 `ios`。本地配置已加入 Git 忽略。

终端入口：

```sh
# 仅发现设备；配置过无线 ADB 地址时仍会尝试重连，不构建、不安装。
node mobile-release/mobile-release.mjs --list
node mobile-release/mobile-release.mjs --dry-run

# 只处理某个平台／指定的设备（--device 可重复）。
node mobile-release/mobile-release.mjs --platform android
node mobile-release/mobile-release.mjs --device 设备ID
node mobile-release/mobile-release.mjs --config /absolute/path/local.json
```

Linux 可用 Node 入口构建和安装 Android；iOS 构建及可双击入口需要 macOS。

## 产物、签名与失败处理

每次运行输出到 `dist/mobile-release/<运行时间>/`，包括 Android APK、每台 iOS 设备对应的签名 `Runner.app`、`build.log` 以及 `summary.json`。时间戳使用 UTC；终端中的到期时间使用本机时区，JSON 到期时间使用 UTC。预览模式不生成产物。

Android 每次运行只构建一次通用 Release APK，再通过 `adb install -r` 逐台升级。配置了 `android/key.properties` 时沿用 release keystore；否则沿用项目现有逻辑，用 debug 证书签署 **Release 模式测试包**。它与商店发布签名是不同概念。若设备已有版本使用其他签名，Android 会拒绝升级；脚本保留失败信息，不自动卸载或清除数据。请使用与旧包相同的签名。

如果 `config/app_config.json` 已存在，脚本保留它；不存在时创建 production 配置，服务器地址为空。安装后在应用设置中填写设备能够访问的服务端地址。不要把电脑的 `127.0.0.1` 用作真机服务地址。

iOS 为每台设备分别构建并保存签名 `.app`，安装前校验对应的描述文件，不生成可公开分发的 IPA。Apple 账号、钥匙串和签名材料保留在本机；不要提交到仓库。

脚本通过 `mobile/flutter_app/build/.mobile-release.lock` 防止同时执行多个构建。若强制关闭终端导致锁残留，先确认没有构建进程，再删除该文件。请勿在它运行时另行执行 Flutter／Xcode 构建。

如未发现设备，先运行 `--list`，检查解锁状态、开发者模式、信任／配对与网络。若 Xcode 签名失败，回到 Runner 的 Signing & Capabilities 检查个人团队、Bundle Identifier 及证书。若部分设备失败，修复后可用 `--device` 单独重试。
