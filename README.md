# Alisten

[Alisten](https://github.com/DiheMoe/alisten) 的客户端，支持 Android、iOS、Linux 和 Windows。

## 安装

在 [Releases](https://github.com/DiheMoe/alisten-app/releases) 下载：

| 文件 | 适用 |
|---|---|
| `Alisten-<版本>-arm64-v8a.apk` | 绝大多数 Android 手机和平板 |
| `Alisten-<版本>-armeabi-v7a.apk` | 32 位 Android 设备，例如部分电视 |
| `Alisten-<版本>-ios-unsigned.ipa` | iOS 15 及以上，未签名，需要用 AltStore、SideStore 或 Sideloadly 以自己的 Apple ID 重签后安装 |
| `Alisten-<版本>-x86_64.AppImage` | 64 位 Linux，加上可执行权限后直接运行；系统需要装有 mpv、GTK 3、libsecret 和 WebKitGTK 4.1 |
| `Alisten-<版本>-windows-x64.zip` | 64 位 Windows，解压后运行里面的 `alisten.exe`，不需要安装 |

App 会向 GitHub 查询本仓库的最新正式版并提示更新，这个请求不带任何凭据。

## 开发

需要 Flutter 3.47.9（版本固定在 `.fvmrc`）。在 Linux 上构建还需要 libsecret、WebKitGTK 4.1 和 libsoup 3 的开发包，运行需要 mpv。

```bash
flutter pub get
flutter run \
  --dart-define=ALISTEN_API_URL=http://<本机地址>:<端口> \
  --dart-define=ALISTEN_ALLOW_CLEARTEXT=true
```

| 参数 | 说明 |
|---|---|
| `ALISTEN_API_URL` | 默认连接的服务器地址。正式构建只接受 HTTPS |
| `ALISTEN_ALLOW_CLEARTEXT` | 设为 `true` 时允许连接 HTTP 地址，只用于本地开发 |
| `ALISTEN_LINK_HOST` | 邀请链接和分享链接的域名，默认取 `ALISTEN_API_URL` 的域名 |

提交前的检查，与 CI 相同：

```bash
dart run tool/protocol_generator.dart --check
dart run tool/check_imports.dart
dart format --output=none --set-exit-if-changed .
flutter analyze --fatal-warnings --fatal-infos
flutter test
```

### 协议

`lib/core/protocol/` 下的 `*.gen.dart` 由服务端的 `protocol/idl.json` 生成，不手工修改。`protocol.lock` 固定了 IDL 的下载地址和校验值：

```bash
dart run tool/protocol_generator.dart                    # 按 protocol.lock 重新生成
dart run tool/protocol_generator.dart --source idl.json  # 用本地的 IDL 生成，联调时使用
```

## 许可

[MIT](LICENSE)。
