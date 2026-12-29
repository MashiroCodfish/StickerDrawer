# 贴纸抽屉 / Sticker Drawer

**您在Telegram里喜欢的贴纸现在可以轻松在各个app里发送了！**

<table>
  <tr>
    <td align="center" width="31.6%"><img src="demo/qq.gif" width="100%" alt="在 QQ 聊天窗口里拖放贴纸"></td>
    <td align="center" width="31.6%"><img src="demo/x.gif" width="100%" alt="在 X 私信中发送猫猫动图"></td>
    <td align="center" width="36.8%"><img src="demo/messages.gif" width="100%" alt="在 iMessage 里拖入贴纸并发送"></td>
  </tr>
  <tr>
    <td align="center"><strong>QQ</strong></td>
    <td align="center"><strong>X</strong></td>
    <td align="center"><strong>iMessage</strong></td>
  </tr>
</table>

[下载最新版 / Download](https://github.com/MashiroCodfish/StickerDrawer/releases/latest)

贴纸抽屉是一款非官方 iPhone 贴纸键盘，通过 [Telegram API](https://core.telegram.org/api/terms) 同步你选择的贴纸包和收藏。主 App 在本机把贴纸转换为 PNG 或循环 GIF，键盘可以把图片拖到支持图片拖放的聊天窗口。支持 iOS 16 及以上版本，可在简体中文和英语之间切换。

Sticker Drawer is an unofficial iPhone keyboard for iOS 16 and later. It uses the Telegram API to sync selected sticker packs and favorites. The app converts stickers to PNG or animated GIF on your device. Drag a sticker into a compatible chat or long-press it to copy it. The interface supports English and Simplified Chinese.

## 安装和使用

1. 侧载 IPA 时，需要为主 App 和键盘扩展重新签名。保留 `PlugIns/StickerKeyboard.appex`，并让两个目标使用同一个有效的 App Group。只运行主 App 的容器无法将扩展添加到系统键盘。
2. 用已有的 Telegram 账号登录，在「我的贴纸」中打开想用的贴纸包。首次同步需要下载和转换，完成后可以离线使用。
3. 在系统「设置 → 通用 → 键盘 → 键盘 → 添加新键盘」中选择贴纸抽屉，再开启「允许完全访问」。回到 App 的「键盘设置与试用」，长按地球图标切换到贴纸抽屉。
4. 按住贴纸拖入聊天窗口。接收应用不支持拖放时，可以长按复制或分享。接收方是否播放动图取决于对应应用。

主 App 通过 TDLib 直接连接 Telegram，登录会话保存在主 App 私有目录。键盘使用完全访问权限读写共享目录里的贴纸和偏好设置。键盘不联网，不读取聊天内容或剪贴板。清除同步数据会移除本机收藏和删除记录，保留 Telegram 账号里的内容。

## Install and use

Re-sign the app and its keyboard extension with a shared App Group. Sign in with your Telegram phone number and enable a pack. In iOS Settings, open General → Keyboard → Keyboards → Add New Keyboard. Choose Sticker Drawer and enable Allow Full Access. Switch keyboards with the globe key and try dragging an image in Keyboard Setup & Test.

The main app connects directly to Telegram through TDLib and keeps the session in private storage. The keyboard uses Full Access for local stickers and preferences. It makes no network requests and does not read your messages or clipboard.

## 从源码构建 / Build from source

需要 Apple Silicon Mac、完整的 Xcode 和 iOS 26 或更新的 SDK。首次构建先在项目根目录运行以下命令。脚本下载并校验 libvpx 和 OpenSSL，分别为 iPhone 和 arm64 模拟器构建。Swift Package Manager 的版本记录在 [Package.resolved](TGStickerKeyboard.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved)。

```sh
./Scripts/build-vendor.sh
cp -n Config/Local.xcconfig.example Config/Local.xcconfig
open TGStickerKeyboard.xcodeproj
```

- 在 `Config/Local.xcconfig` 设置自己的 `HOST_BUNDLE_IDENTIFIER` 和 `DEVELOPMENT_TEAM`。如果主包名为 `com.example.drawer`，扩展包名为 `com.example.drawer.keyboard`，两个目标的共享组为 `group.com.example.drawer`。选择 `StickerDrag` 方案，在真机上运行。
- 在 [my.telegram.org/apps](https://my.telegram.org/apps) 申请自己的 API ID 和 API Hash。填写 `TELEGRAM_API_ID` 和 `TELEGRAM_API_HASH` 后，用户可以直接用手机号登录。留空时，用户首次运行要先填写应用凭据。`Config/Local.xcconfig` 由 Git 忽略。
- 打包脚本使用 `Config/Base.xcconfig` 中的公开包名。下面第一条命令生成不含凭据的 IPA。只有第二条会将本机的 Telegram 应用凭据写入主 App 的 `Info.plist`。**拿到该 IPA 的人都能提取这对凭据。**

```sh
./Scripts/package-ipa.sh StickerDrawer.ipa
./Scripts/package-ipa.sh StickerDrawer-embedded.ipa --embed-telegram-api
```

On an Apple Silicon Mac with Xcode and the iOS 26 SDK or newer, run the setup commands above. Configure your signing team and host Bundle ID in `Config/Local.xcconfig`. Both targets need `group.<host bundle ID>`. Run the `StickerDrag` scheme. For your own builds, obtain your own Telegram API credentials. The packaging script uses the public Bundle ID and omits credentials by default. With `--embed-telegram-api`, anyone with the IPA can extract them. Both outputs require re-signing for installation.

## 源码和许可 / Source and licenses

本项目源码采用 [GPL-2.0-or-later](LICENSE)。Telegram 登录、转码、WebM 解析和键盘导航改编或参考了 Alan Ye 的 [Shiiru](https://github.com/at-wr/shiiru/tree/185f5c69e23ca08a53b524348d8fc3bac837517c)。本版链接了 Apache-2.0 组件，按 [GPL 第 3 版](Host/Licenses/StickerDrawer.txt) 分发组合后的程序，详见 [Apache 许可兼容性说明](https://www.apache.org/licenses/GPL-compatibility.html)。各组件保留各自的[版权和许可声明](Host/Licenses)。

Project code is licensed under GPL-2.0-or-later. This combined build is distributed under GPL version 3. The release source archive contains the app, keyboard, build scripts and dependency pins. Upstream source is available at the following revisions.

- [TDLibKit](https://github.com/Swiftgram/TDLibKit/tree/8cac7f1e120edb037cde0f287152c2a8262166a0), [TDLibFramework](https://github.com/Swiftgram/TDLibFramework/tree/efd2ea40a4b1db22042f8066f5f5a05f7355ed41), [TDLib 1.8.66 and SQLCipher](https://github.com/tdlib/td/tree/07d3a0973f5113b0827a04d54a93aaaa9e288348)
- [Lottie 4.5.2](https://github.com/airbnb/lottie-ios/tree/4.5.2), [Lottie Swift package](https://github.com/airbnb/lottie-spm/tree/04f2fd18cc9404a0a0917265a449002674f24ec9)
- [libvpx 1.17.0](https://github.com/webmproject/libvpx/tree/v1.17.0), [OpenSSL 3.5.10](https://github.com/openssl/openssl/tree/openssl-3.5.10)
