import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:alisten/app/app_version.dart';
import 'package:alisten/app/assembly.dart';
import 'package:alisten/app/router.dart';
import 'package:alisten/core/api/api_error.dart';
import 'package:alisten/core/logging/app_log.dart';
import 'package:alisten/core/protocol/protocol.gen.dart' show protocolVersion;
import 'package:alisten/domain/member/account.dart';
import 'package:alisten/domain/member/member.dart';
import 'package:alisten/features/identity/index.dart';
import 'package:alisten/features/settings/index.dart';
import 'package:alisten/features/update/index.dart';
import 'package:alisten/shared/theme/alisten_colors.dart';
import 'package:alisten/shared/theme/alisten_theme.dart';
import 'package:alisten/shared/ui/alisten_icons.dart';
import 'package:alisten/shared/ui/alisten_text_field.dart';
import 'package:alisten/shared/ui/alisten_toggle.dart';
import 'package:alisten/shared/ui/busy_indicator.dart';
import 'package:alisten/shared/ui/icon_circle_button.dart';
import 'package:alisten/shared/ui/pill_button.dart';
import 'package:alisten/shared/ui/pressable.dart';
import 'package:alisten/shared/ui/toast.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../app/app_test_harness.dart';
import '../../../core/avatar/avatar_test_doubles.dart';
import '../../../core/cache/cover_cache_test_doubles.dart';
import '../../lobby/lobby_test_doubles.dart';
import '../../update/update_test_doubles.dart';
import '../settings_test_doubles.dart';

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(AlistenTextField, label),
  matching: find.byType(EditableText),
);

Future<void> _openProfileSheet(WidgetTester tester) async {
  await tester.tap(find.text('编辑资料'));
  await tester.pumpAndSettle();
}

Future<void> _openSettings(
  WidgetTester tester, {
  MediaQueryData system = const MediaQueryData(),
  FakeAlistenApi? api,
  FakeCredentialStore? credentials,
  FakeNotificationGateway? notifications,
  FakeSystemSettings? systemSettings,
  FakeCoverCache? coverCache,
  FakeAvatarCache? avatarCache,
  FakeReleaseSource? releases,
  Map<String, Object> preferences = const {},
  SettingsSection? at,
}) async {
  tester.view
    ..physicalSize = const Size(360, 780) * 3
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await pumpAlistenApp(
    tester,
    system: system,
    api: api,
    credentials: credentials,
    notifications: notifications,
    systemSettings: systemSettings,
    coverCache: coverCache,
    avatarCache: avatarCache,
    releases: releases,
    preferences: preferences,
  );
  appContainer(tester).read(routerProvider).go('/settings');
  await tester.pumpAndSettle();
  if (at != null) {
    appContainer(tester).read(routerProvider).go('/settings/${at.path}');
    await tester.pumpAndSettle();
  }
}

// 测试绑定不登记 Flutter 工具生成的 NOTICES（发布版由 ServicesBinding 登记），
// 这里按同样格式登记本次构建的 NOTICES，页面才会列出真实的依赖。
void _registerBuiltNotices() {
  LicenseRegistry.addLicense(() async* {
    final compressed = await rootBundle.load('NOTICES.Z');
    final notices = utf8.decode(gzip.decode(compressed.buffer.asUint8List()));
    for (final license in notices.split('\n${'-' * 80}\n')) {
      final split = license.indexOf('\n\n');
      if (split < 0) continue;
      yield LicenseEntryWithLineBreaks(
        license.substring(0, split).split('\n'),
        license.substring(split + 2),
      );
    }
  });
}

Future<void> _showLicense(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    300,
    scrollable: find
        .descendant(
          of: find.byType(LicensesScreen),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
}

Future<void> _show(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

Finder get _recordToggle => find.byWidgetPredicate(
  (widget) => widget is AlistenToggle && widget.semanticLabel == '记录播放历史',
);

AlistenToggle _recordSwitch(WidgetTester tester) =>
    tester.widget<AlistenToggle>(_recordToggle);

void main() {
  testWidgets('the settings leave out what follows the system or the player, '
      'and name no roles', (tester) async {
    await _openSettings(tester);

    const absent = ['界面字号', '资源档位', '减少动态效果', '本机音量', '房主', '管理员'];
    for (final text in absent) {
      expect(find.textContaining(text), findsNothing, reason: text);
    }
    for (final section in SettingsSection.values) {
      await _openSettings(tester, at: section);
      for (final text in absent) {
        expect(
          find.textContaining(text),
          findsNothing,
          reason: '$text in ${section.title}',
        );
      }
    }
    await _openSettings(tester, at: SettingsSection.about);
    expect(find.text(protocolVersion), findsOneWidget);
    expect(find.text(appVersion), findsOneWidget);
  });

  Future<void> pumpDirect(
    WidgetTester tester, {
    Widget? accountActions,
    Widget? page,
    FakeAlistenApi? api,
    FakeCredentialStore? credentials,
  }) async {
    tester.view
      ..physicalSize = const Size(360, 780) * 3
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: await alistenAppOverrides(
          api: api,
          credentials: credentials,
        ),
        child: MaterialApp(
          theme: buildAlistenTheme(AlistenColors.brandScheme(Brightness.dark)),
          home:
              page ??
              AccountSettingsScreen(
                onProfileResult: (_) {},
                accountActions: accountActions,
              ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the account group shows the actions it is given', (
    tester,
  ) async {
    await pumpDirect(tester, accountActions: const Text('账号操作'));
    expect(find.text('账号'), findsOneWidget);
    expect(find.text('账号操作'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('账号操作')).dy,
      greaterThan(tester.getTopLeft(find.text('账号')).dy),
    );
  });

  Future<void> expectSubtitle(
    WidgetTester tester,
    String label, {
    Account? account,
    bool restored = true,
  }) async {
    final api = FakeAlistenApi()..account = account;
    final credentials = FakeCredentialStore()
      ..memberToken = account == null ? 'guest-token' : 'account-token';
    if (!restored) {
      api
        ..getMeError = Exception('offline')
        ..createMemberError = Exception('offline');
      credentials.memberToken = null;
    }
    await pumpDirect(tester, api: api, credentials: credentials);
    if (restored) {
      await ProviderScope.containerOf(
        tester.element(find.byType(AccountSettingsScreen)),
      ).read(identityControllerProvider.notifier).restore();
      await tester.pumpAndSettle();
    }
    expect(find.text(label), findsOneWidget);
  }

  testWidgets('a restored guest is labelled as a guest', (tester) async {
    await expectSubtitle(tester, '游客');
  });

  testWidgets('before any identity exists the subtitle says so', (
    tester,
  ) async {
    await expectSubtitle(tester, '还没有身份', restored: false);
  });

  testWidgets('a registered account shows its username under the name', (
    tester,
  ) async {
    await expectSubtitle(
      tester,
      '@mao',
      account: const Account(username: 'mao', github: false),
    );
  });

  testWidgets('a GitHub-only account is labelled as such', (tester) async {
    await expectSubtitle(
      tester,
      '用 GitHub 登录的账号',
      account: const Account(github: true),
    );
  });

  testWidgets('the play history switch shows the value the server keeps, '
      'and one the server takes stays', (tester) async {
    final api = FakeAlistenApi()..recordListens = false;
    await _openSettings(
      tester,
      at: SettingsSection.privacy,
      api: api,
      credentials: FakeCredentialStore()..memberToken = 'stored-token',
    );
    await _show(tester, _recordToggle);
    expect(_recordSwitch(tester).value, isFalse);

    await tester.tap(_recordToggle);
    await tester.pumpAndSettle();

    expect(api.listenRecordingWrites, [true]);
    expect(_recordSwitch(tester).value, isTrue);
  });

  testWidgets('a play history switch the server refuses goes back and says '
      'why', (tester) async {
    final api = FakeAlistenApi()
      ..setListenRecordingError = const ApiException(
        code: 'INTERNAL',
        message: '服务器出错了',
        status: 500,
      );
    await _openSettings(
      tester,
      at: SettingsSection.privacy,
      api: api,
      credentials: FakeCredentialStore()..memberToken = 'stored-token',
    );
    await _show(tester, _recordToggle);
    expect(_recordSwitch(tester).value, isTrue);

    await tester.tap(_recordToggle);
    await tester.pumpAndSettle();

    expect(_recordSwitch(tester).value, isTrue);
    expect(find.text('服务器出错了'), findsOneWidget);
  });

  testWidgets('a play history switch with an unknown result goes back and '
      'says it was read again', (tester) async {
    final api = FakeAlistenApi()
      ..setListenRecordingError = const ApiException(
        code: LocalErrorCodes.network,
        message: '网络请求失败，请检查网络后重试。',
        status: null,
      );
    await _openSettings(
      tester,
      at: SettingsSection.privacy,
      api: api,
      credentials: FakeCredentialStore()..memberToken = 'stored-token',
    );
    await _show(tester, _recordToggle);
    // 服务端其实已经保存，只是答复丢了。
    api.recordListens = false;

    await tester.tap(_recordToggle);
    await tester.pumpAndSettle();

    expect(find.text('没能确认是否保存，已重新读取'), findsOneWidget);
    expect(_recordSwitch(tester).value, isFalse);
  });

  testWidgets('a play history switch takes no second change while the server '
      'answers the first', (tester) async {
    final api = FakeAlistenApi();
    final gate = api.setListenRecordingGate = Completer<void>();
    await _openSettings(
      tester,
      at: SettingsSection.privacy,
      api: api,
      credentials: FakeCredentialStore()..memberToken = 'stored-token',
    );
    await _show(tester, _recordToggle);

    await tester.tap(_recordToggle);
    await tester.pump();
    expect(_recordSwitch(tester).value, isFalse);
    await tester.tap(_recordToggle);
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();

    expect(api.listenRecordingWrites, [false]);
    expect(_recordSwitch(tester).value, isFalse);
  });

  testWidgets('without an identity the play history switch shows the default '
      'of a new guest, and a change creates the guest it is saved on', (
    tester,
  ) async {
    final api = FakeAlistenApi();
    final credentials = FakeCredentialStore();
    await _openSettings(
      tester,
      api: api,
      credentials: credentials,
      at: SettingsSection.privacy,
    );
    await _show(tester, _recordToggle);

    expect(_recordSwitch(tester).value, isTrue);
    expect(_recordSwitch(tester).onChanged, isNotNull);
    expect(find.text('没有读到这项设置'), findsNothing);
    expect(find.text('重试'), findsNothing);
    expect(api.createMemberCalls, 0);

    await tester.tap(_recordToggle);
    await tester.pumpAndSettle();

    expect(api.createMemberCalls, 1);
    expect(api.listenRecordingWrites, [false]);
    expect(credentials.memberToken, 'new-member-token');
    expect(_recordSwitch(tester).value, isFalse);
  });

  testWidgets('opening the settings reads the play history switch again, '
      'even for a member already known', (tester) async {
    final api = FakeAlistenApi();
    tester.view
      ..physicalSize = const Size(360, 780) * 3
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await pumpAlistenApp(
      tester,
      api: api,
      credentials: FakeCredentialStore()..memberToken = 'stored-token',
    );
    expect(api.getMeCalls, 1);
    expect(
      appContainer(tester).read(identityControllerProvider).member,
      isNotNull,
    );
    appContainer(tester).read(routerProvider).go('/settings');
    await tester.pumpAndSettle();
    expect(api.getMeCalls, 2, reason: 'the settings read it on opening');
    // 例如在 Web 上关掉了。
    api.recordListens = false;

    await tester.tap(find.text('隐私与记录'));
    await tester.pumpAndSettle();
    await _show(tester, _recordToggle);

    expect(api.getMeCalls, 3, reason: 'and the page of the switch again');
    expect(_recordSwitch(tester).value, isFalse);
  });

  testWidgets('without a member the play history row has no switch: it says '
      'it is reading, then that it could not, and reads again on retry', (
    tester,
  ) async {
    final api = FakeAlistenApi()..getMeResult = Completer<Member>();
    await pumpDirect(
      tester,
      page: PrivacySettingsScreen(onNotice: (_, _) {}, onOpenHistory: () {}),
      api: api,
      credentials: FakeCredentialStore()..memberToken = 'stored-token',
    );
    await _show(tester, find.text('记录播放历史'));
    expect(find.text('正在读取…'), findsOneWidget);
    expect(_recordToggle, findsNothing);
    expect(find.text('重试'), findsNothing);

    api.getMeResult!.completeError(
      const ApiException(
        code: LocalErrorCodes.network,
        message: '网络请求失败，请检查网络后重试。',
        status: null,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('没有读到这项设置'), findsOneWidget);
    expect(find.text('正在读取…'), findsNothing);
    expect(_recordToggle, findsNothing);

    final reads = api.getMeCalls;
    api
      ..recordListens = false
      ..getMeResult = Completer<Member>();
    await tester.tap(find.text('重试'));
    await tester.pump();

    expect(api.getMeCalls, reads + 1);
    expect(find.text('正在读取…'), findsOneWidget);
    expect(find.text('重试'), findsNothing);

    api.getMeResult!.complete(FakeAlistenApi.member);
    await tester.pumpAndSettle();

    expect(find.text('正在读取…'), findsNothing);
    expect(_recordSwitch(tester).value, isFalse);
    expect(_recordSwitch(tester).onChanged, isNotNull);
  });

  testWidgets('the play history row reads its title together with what it '
      'says while there is no switch', (tester) async {
    final semantics = tester.ensureSemantics();
    final api = FakeAlistenApi()..getMeError = Exception('offline');
    await pumpDirect(
      tester,
      page: PrivacySettingsScreen(onNotice: (_, _) {}, onOpenHistory: () {}),
      api: api,
      credentials: FakeCredentialStore()..memberToken = 'stored-token',
    );
    await _show(tester, find.text('记录播放历史'));

    expect(
      tester.getSemantics(find.text('记录播放历史')).label,
      allOf(contains('记录播放历史'), contains('没有读到这项设置')),
    );
    semantics.dispose();
  });

  testWidgets('signing out while the profile could not be read does not '
      'leave the row saying the setting was not read', (tester) async {
    final api = FakeAlistenApi()..getMeError = Exception('offline');
    await _openSettings(
      tester,
      at: SettingsSection.privacy,
      api: api,
      credentials: FakeCredentialStore()..memberToken = 'stored-token',
    );
    await _show(tester, find.text('记录播放历史'));
    expect(find.text('没有读到这项设置'), findsOneWidget);

    api
      ..getMeError = null
      ..createMemberGate = Completer<void>();
    unawaited(
      appContainer(tester)
          .read(identityControllerProvider.notifier)
          .signOut((server) => server.logout()),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('没有读到这项设置'), findsNothing);
    expect(find.text('正在读取…'), findsOneWidget);

    api.createMemberGate!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('signing in on a child page reads the play history switch '
      'again when the first read failed', (tester) async {
    final api = FakeAlistenApi();
    await _openSettings(tester, api: api, at: SettingsSection.privacy);
    await _show(tester, _recordToggle);
    final reads = api.getMeCalls;
    api.getMeResult = Completer<Member>();

    final adopting = appContainer(tester)
        .read(identityControllerProvider.notifier)
        .adoptSession(
          (server) => server.login(username: 'mao', password: 'password1'),
        );
    await tester.pump();
    expect(api.getMeCalls, reads + 1);
    api.recordListens = false;
    api.getMeResult!.completeError(Exception('offline'));
    api.getMeResult = null;
    await adopting;
    await tester.pumpAndSettle();

    expect(api.getMeCalls, reads + 2);
    expect(_recordSwitch(tester).value, isFalse);
  });

  testWidgets('the history and switch a former version kept on the device '
      'are neither read, changed nor removed', (tester) async {
    const history = '[{"title":"旧歌"}]';
    final api = FakeAlistenApi();
    await _openSettings(
      tester,
      at: SettingsSection.privacy,
      api: api,
      preferences: {
        'alisten.play-history': history,
        'alisten.play-history.enabled': false,
      },
    );
    appContainer(tester).read(routerProvider).go('/history');
    await tester.pumpAndSettle();
    appContainer(tester).read(routerProvider).go('/settings/privacy');
    await tester.pumpAndSettle();
    await _show(tester, _recordToggle);

    await tester.tap(_recordToggle);
    await tester.pumpAndSettle();

    expect(api.listenRecordingWrites, [false]);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('alisten.play-history'), history);
    expect(preferences.getBool('alisten.play-history.enabled'), isFalse);
  });

  testWidgets('long long short long long short, or short short long short '
      'short long, on the version row opens the servers, and the row still '
      'reads as the version alone', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view
      ..physicalSize = const Size(360, 780) * 3
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    var opened = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: await alistenAppOverrides(),
        child: MaterialApp(
          theme: buildAlistenTheme(AlistenColors.brandScheme(Brightness.dark)),
          home: AboutSettingsScreen(
            appVersion: appVersion,
            protocolVersion: protocolVersion,
            onNotice: (_, _) {},
            onOpenLicenses: () {},
            onOpenServers: () => opened++,
            onOpenAdmin: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _show(tester, find.text('版本'));
    final row = find.text('版本');
    // TapRhythm 包在合并语义的版本行之外，点按动作会出现在外层节点上。
    void expectNoTap() {
      for (
        SemanticsNode? node = tester.getSemantics(row);
        node != null;
        node = node.parent
      ) {
        expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
      }
    }

    expectNoTap();
    expect(
      tester.getSemantics(row).label,
      allOf(contains('版本'), contains(appVersion)),
    );

    for (final (times, beats) in [
      [true, true, false, true, true, false],
      [false, false, true, false, false, true],
    ].indexed) {
      for (final (index, long) in beats.indexed) {
        expect(opened, times, reason: 'before beat ${index + 1} of $beats');
        final gesture = await tester.startGesture(tester.getCenter(row));
        await tester.pump(Duration(milliseconds: long ? 500 : 100));
        await gesture.up();
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(opened, times + 1, reason: '$beats');
    }

    expectNoTap();
    await tester.pumpWidget(const SizedBox());
    semantics.dispose();
  });

  testWidgets('short short short long twice on the version row, then a 2 s '
      'hold, opens the site admin; the beats alone open nothing', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(360, 780) * 3
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    var servers = 0;
    var admin = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: await alistenAppOverrides(),
        child: MaterialApp(
          theme: buildAlistenTheme(AlistenColors.brandScheme(Brightness.dark)),
          home: AboutSettingsScreen(
            appVersion: appVersion,
            protocolVersion: protocolVersion,
            onNotice: (_, _) {},
            onOpenLicenses: () {},
            onOpenServers: () => servers++,
            onOpenAdmin: () => admin++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _show(tester, find.text('版本'));
    final row = tester.getCenter(find.text('版本'));
    Future<void> fate() async {
      for (final long in [
        false,
        false,
        false,
        true,
        false,
        false,
        false,
        true,
      ]) {
        final gesture = await tester.startGesture(row);
        await tester.pump(Duration(milliseconds: long ? 500 : 100));
        await gesture.up();
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    await fate();
    await tester.pump(const Duration(seconds: 2));
    expect(admin, 0, reason: 'the beats alone');
    expect(servers, 0);

    await fate();
    final hold = await tester.startGesture(row);
    await tester.pump(const Duration(milliseconds: 1999));
    expect(admin, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(admin, 1);
    await hold.up();
    await tester.pumpAndSettle();

    expect(admin, 1);
    expect(servers, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a theme chosen takes effect at once and is kept', (
    tester,
  ) async {
    await _openSettings(
      tester,
      at: SettingsSection.appearance,
      system: const MediaQueryData(platformBrightness: Brightness.dark),
    );
    Brightness brightness() =>
        Theme.of(tester.element(find.text('外观'))).brightness;
    expect(
      brightness(),
      Brightness.dark,
      reason:
          'the default follows the '
          'system',
    );

    // 主题是右边的下拉菜单：点开它，再选浅色。
    await tester.tap(find.text('跟随系统'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('浅色'));
    await tester.pumpAndSettle();

    expect(brightness(), Brightness.light);
    expect(find.text('浅色'), findsOneWidget);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('alisten.theme'), 'light');
  });

  testWidgets('lyric translations and word-by-word lyrics are on, and each '
      'one turned off is kept on this device', (tester) async {
    await _openSettings(tester, at: SettingsSection.appearance);
    Finder toggle(String label) => find.byWidgetPredicate(
      (widget) => widget is AlistenToggle && widget.semanticLabel == label,
    );
    bool on(String label) => tester.widget<AlistenToggle>(toggle(label)).value;
    await _show(tester, toggle('逐字歌词'));

    expect(find.text('歌词'), findsOneWidget);
    expect(on('显示翻译'), isTrue);
    expect(on('逐字歌词'), isTrue);

    await tester.tap(toggle('显示翻译'));
    await tester.pumpAndSettle();
    expect(on('显示翻译'), isFalse);
    expect(on('逐字歌词'), isTrue);

    await tester.tap(toggle('逐字歌词'));
    await tester.pumpAndSettle();
    expect(on('逐字歌词'), isFalse);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getBool('alisten.lyrics.translation'), isFalse);
    expect(preferences.getBool('alisten.lyrics.words'), isFalse);
  });

  testWidgets('notifications the system refused say so and lead to the '
      'system settings', (tester) async {
    final systemSettings = FakeSystemSettings();
    await _openSettings(
      tester,
      at: SettingsSection.notifications,
      notifications: FakeNotificationGateway(),
      systemSettings: systemSettings,
    );
    await _show(tester, find.text('去系统设置'));

    expect(find.text('已被系统拒绝'), findsOneWidget);
    await tester.tap(find.text('去系统设置'));
    await tester.pump();
    expect(systemSettings.notificationSettingsOpened, 1);
  });

  testWidgets('system settings that cannot be opened say so as a failure', (
    tester,
  ) async {
    final systemSettings = FakeSystemSettings()..opens = false;
    await _openSettings(
      tester,
      at: SettingsSection.notifications,
      notifications: FakeNotificationGateway(),
      systemSettings: systemSettings,
    );
    await _show(tester, find.text('去系统设置'));

    await tester.tap(find.text('去系统设置'));
    await tester.pumpAndSettle();

    expect(find.textContaining('没能打开系统设置'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ToastHost),
        matching: find.byIcon(AlistenIcons.warningCircleFill),
      ),
      findsOneWidget,
    );
  });

  testWidgets('allowed notifications offer no way to the system settings', (
    tester,
  ) async {
    await _openSettings(
      tester,
      at: SettingsSection.notifications,
      notifications: FakeNotificationGateway()..granted = true,
    );
    await _show(tester, find.text('已允许'));

    expect(find.text('去系统设置'), findsNothing);
    expect(find.text('已被系统拒绝'), findsNothing);
  });

  testWidgets('the storage settings, between privacy and about, show how much '
      'covers and avatars take together', (tester) async {
    final coverCache = FakeCoverCache(bytes: (21.4 * 1024 * 1024).round());
    final avatarCache = FakeAvatarCache(bytes: 2 * 1024 * 1024);
    await _openSettings(
      tester,
      coverCache: coverCache,
      avatarCache: avatarCache,
    );

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('存储'), greaterThan(top('隐私与记录')));
    expect(top('存储'), lessThan(top('关于')));
    expect(find.text('23.4 MB'), findsOneWidget, reason: 'summary');

    await tester.tap(find.text('存储'));
    await tester.pumpAndSettle();
    expect(find.text('图片缓存'), findsOneWidget);
    expect(find.text('23.4 MB'), findsOneWidget);
    expect(find.text('封面缓存'), findsNothing);
    expect(find.text('清除缓存'), findsOneWidget);
  });

  group('open-source licenses', () {
    setUpAll(() {
      registerBundledLicenses();
      _registerBuiltNotices();
    });

    // rootBundle 缓存 loadString 的 Future：上一个用例在假时间中留下的 Future
    // 在下一个用例中永远不会完成，许可列表将一直读不出来。
    setUp(rootBundle.clear);

    // gal 在 Android 上带入 commons-imaging，Apache-2.0 要求随分发附上其许可证
    // 和 NOTICE。
    testWidgets('the licenses list commons-imaging with its NOTICE and its '
        'Apache License', (tester) async {
      await _openSettings(tester, at: SettingsSection.about);
      await _show(tester, find.text('开源许可'));
      await tester.tap(find.text('开源许可'));
      await tester.pumpAndSettle();

      await _showLicense(tester, find.text('commons-imaging'));
      expect(find.text('commons-imaging'), findsOneWidget);
      expect(
        find.textContaining(
          'Copyright 2007-2022 The Apache Software Foundation',
        ),
        findsNothing,
      );

      await tester.tap(find.text('commons-imaging'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Apache Commons Imaging Copyright 2007-2022 The Apache Software '
          'Foundation',
        ),
        findsOneWidget,
      );
      await _showLicense(
        tester,
        find.textContaining('Version 2.0, January 2004'),
      );
      expect(find.textContaining('Version 2.0, January 2004'), findsOneWidget);
      await _showLicense(
        tester,
        find.textContaining('END OF TERMS AND CONDITIONS'),
      );
      expect(
        find.textContaining('END OF TERMS AND CONDITIONS'),
        findsOneWidget,
      );
    });

    testWidgets('the about section opens the licenses of the bundled font and '
        'of the dependencies, each expanding to its full text', (tester) async {
      await _openSettings(tester, at: SettingsSection.about);
      await _show(tester, find.text('开源许可'));
      await tester.tap(find.text('开源许可'));
      await tester.pumpAndSettle();

      await _showLicense(tester, find.text('dio'));
      expect(find.text('dio'), findsOneWidget);
      await _showLicense(tester, find.text('Plus Jakarta Sans'));
      expect(
        find.textContaining('SIL OPEN FONT LICENSE Version 1.1'),
        findsNothing,
      );

      await tester.tap(find.text('Plus Jakarta Sans'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('SIL OPEN FONT LICENSE Version 1.1'),
        findsOneWidget,
      );
      expect(
        find.textContaining('The Plus Jakarta Sans Project Authors'),
        findsOneWidget,
      );

      await tester.tap(find.text('Plus Jakarta Sans'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('SIL OPEN FONT LICENSE Version 1.1'),
        findsNothing,
      );

      await tester.tap(
        find.byWidgetPredicate(
          (widget) =>
              widget is IconCircleButton && widget.semanticLabel == '返回',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LicensesScreen), findsNothing);
      expect(find.text('开源许可'), findsOneWidget);
    });
  });

  group('checking for updates from the about section', () {
    // 启动时的自动检查已用掉一次请求，之后都是手动检查。
    Future<FakeReleaseSource> openAbout(
      WidgetTester tester, {
      Map<String, Object> preferences = const {},
    }) async {
      final releases = FakeReleaseSource();
      await _openSettings(
        tester,
        releases: releases,
        preferences: preferences,
        at: SettingsSection.about,
      );
      await _show(tester, find.text('检查更新'));
      expect(find.text('协议版本'), findsOneWidget);
      return releases;
    }

    Finder toastIcon(IconData icon) => find.descendant(
      of: find.byType(ToastHost),
      matching: find.byIcon(icon),
    );

    testWidgets('says the app is up to date', (tester) async {
      final releases = await openAbout(tester);
      final launchCalls = releases.calls;

      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();

      expect(releases.calls, launchCalls + 1);
      expect(find.text('已是最新版本'), findsOneWidget);
      expect(find.textContaining('发现新版本'), findsNothing);
    });

    testWidgets('shows the panel of a newer version, even one skipped '
        'before', (tester) async {
      final releases = await openAbout(
        tester,
        preferences: {'alisten.update.skipped-version': '9.0.0'},
      );
      releases.release = testRelease(tag: 'v9.0.0');

      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();

      expect(find.text('发现新版本 9.0.0'), findsOneWidget);
      expect(find.text('已是最新版本'), findsNothing);
    });

    testWidgets('that fails says so as a failure', (tester) async {
      final releases = await openAbout(tester);
      releases.error = const ReleaseUnavailable();

      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();

      expect(find.text('检查更新失败，请稍后再试。'), findsOneWidget);
      expect(toastIcon(AlistenIcons.warningCircleFill), findsOneWidget);
    });

    testWidgets('shows the check in progress and cannot be started again '
        'meanwhile', (tester) async {
      final semantics = tester.ensureSemantics();
      final releases = await openAbout(tester);
      final launchCalls = releases.calls;
      final holding = releases.holding = Completer<void>();

      await tester.tap(find.text('检查更新'));
      await tester.pump();
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('检查更新'),
            matching: find.byType(Pressable),
          ),
          matching: find.byType(BusyIndicator),
        ),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(find.text('检查更新')),
        isSemantics(value: busySemanticValue),
      );
      await tester.tap(find.text('检查更新'), warnIfMissed: false);
      await tester.pump();
      expect(releases.calls, launchCalls + 1);

      holding.complete();
      await tester.pumpAndSettle();
      expect(find.text('已是最新版本'), findsOneWidget);
      expect(find.byType(BusyIndicator), findsNothing);
      semantics.dispose();
    });
  });

  testWidgets('the image cache size shows a placeholder until it is '
      'measured', (tester) async {
    final measuring = Completer<void>();
    await _openSettings(
      tester,
      at: SettingsSection.storage,
      coverCache: FakeCoverCache(bytes: 10 * 1024)..measuring = measuring,
    );
    await _show(tester, find.text('清除缓存'));
    expect(find.text('计算中…'), findsOneWidget);

    measuring.complete();
    await tester.pumpAndSettle();

    expect(find.text('计算中…'), findsNothing);
    // 不足 0.1 MB 的缓存不显示为“0.0 MB”，以免看起来像是空的。
    expect(find.text('0.1 MB'), findsOneWidget);
  });

  testWidgets('an image cache size that cannot be measured says so', (
    tester,
  ) async {
    final measuring = Completer<void>();
    await _openSettings(
      tester,
      at: SettingsSection.storage,
      coverCache: FakeCoverCache()..measuring = measuring,
    );
    await _show(tester, find.text('清除缓存'));

    measuring.completeError(const FileSystemException('unreadable'));
    await tester.pumpAndSettle();

    expect(find.text('计算中…'), findsNothing);
    expect(find.text('无法计算'), findsOneWidget);
  });

  testWidgets('clearing the image cache empties covers and avatars once and '
      'shows it empty', (tester) async {
    final clearing = Completer<void>();
    final cache = FakeCoverCache(bytes: 5 * 1024 * 1024)..clearing = clearing;
    final avatars = FakeAvatarCache(bytes: 1024 * 1024);
    await _openSettings(
      tester,
      coverCache: cache,
      avatarCache: avatars,
      at: SettingsSection.storage,
    );
    await _show(tester, find.text('清除缓存'));
    expect(find.text('6.0 MB'), findsOneWidget);
    PillButton clear() =>
        tester.widget<PillButton>(find.widgetWithText(PillButton, '清除缓存'));

    await tester.tap(find.text('清除缓存'));
    await tester.pump();
    expect(clear().busy, isTrue);
    await tester.tap(find.text('清除缓存'));
    await tester.pump();

    clearing.complete();
    await tester.pumpAndSettle();

    expect(cache.clears, 1);
    expect(avatars.clears, 1);
    expect(find.text('0 MB'), findsOneWidget);
    expect(clear().busy, isFalse);
    expect(find.text('已清除图片缓存'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ToastHost),
        matching: find.byIcon(AlistenIcons.checkCircleFill),
      ),
      findsOneWidget,
    );
  });

  testWidgets('an image cache that cannot be cleared says so as a failure, '
      'and still clears what it can', (tester) async {
    final cache = FakeCoverCache(bytes: 5 * 1024 * 1024)
      ..clearError = const FileSystemException('busy');
    final avatars = FakeAvatarCache(bytes: 1024 * 1024);
    await _openSettings(
      tester,
      coverCache: cache,
      avatarCache: avatars,
      at: SettingsSection.storage,
    );
    await _show(tester, find.text('清除缓存'));

    await tester.tap(find.text('清除缓存'));
    await tester.pumpAndSettle();

    expect(cache.clears, 1);
    expect(avatars.clears, 1);
    expect(find.text('没能清除图片缓存，请稍后再试。'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ToastHost),
        matching: find.byIcon(AlistenIcons.warningCircleFill),
      ),
      findsOneWidget,
    );
    expect(find.text('5.0 MB'), findsOneWidget);
    expect(find.text('已清除图片缓存'), findsNothing);
  });

  testWidgets('a profile that could not be loaded at startup is loaded by '
      'the settings', (tester) async {
    final api = FakeAlistenApi()
      ..getMeError = const ApiException(
        code: LocalErrorCodes.network,
        message: '网络不可用',
        status: null,
      );
    final credentials = FakeCredentialStore()..memberToken = 'stored-token';
    tester.view
      ..physicalSize = const Size(360, 780) * 3
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await pumpAlistenApp(tester, api: api, credentials: credentials);
    expect(api.getMeCalls, 1);

    api.getMeError = null;
    appContainer(tester).read(routerProvider).go('/settings');
    await tester.pumpAndSettle();

    expect(api.getMeCalls, 2);
    expect(find.text('听众'), findsOneWidget);
    await tester.tap(find.text('听众'));
    await tester.pumpAndSettle();
    await _openProfileSheet(tester);
    expect(tester.widget<EditableText>(_field('昵称')).controller.text, '听众');
  });

  testWidgets('a server switch closes the profile sheet, so what was typed '
      'never reaches the next identity', (tester) async {
    final api = FakeAlistenApi();
    await _openSettings(
      tester,
      at: SettingsSection.account,
      api: api,
      credentials: FakeCredentialStore()..memberToken = 'stored-token',
    );
    await _openProfileSheet(tester);
    await tester.enterText(_field('昵称'), '新昵称');
    await tester.pump();

    unawaited(
      appContainer(tester)
          .read(identityControllerProvider.notifier)
          .resetForServerChange(),
    );
    await tester.pumpAndSettle();

    expect(find.byType(EditableText), findsNothing);
    expect(api.updateMeCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the account group shows the profile and leads to a sheet that '
      'edits it, saving only once something changed', (tester) async {
    final api = FakeAlistenApi();
    await _openSettings(
      tester,
      at: SettingsSection.account,
      api: api,
      credentials: FakeCredentialStore()..memberToken = 'stored-token',
    );

    expect(find.text('听众'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    await _openProfileSheet(tester);
    expect(find.text('编辑资料'), findsNWidgets(2), reason: 'row and sheet');
    PillButton save() =>
        tester.widget<PillButton>(find.widgetWithText(PillButton, '保存资料'));
    expect(save().onPressed, isNull);

    await tester.enterText(_field('昵称'), '新昵称');
    await tester.pump();
    expect(save().onPressed, isNotNull);
    await tester.enterText(_field('昵称'), '听众');
    await tester.pump();
    expect(save().onPressed, isNull);
    expect(api.updateMeCalls, 0);
  });

  testWidgets('the profile is saved with its own button, and settings are '
      'not', (tester) async {
    final api = FakeAlistenApi();
    await _openSettings(
      tester,
      at: SettingsSection.appearance,
      api: api,
      credentials: FakeCredentialStore()..memberToken = 'stored-token',
    );
    await tester.tap(find.text('跟随系统'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    expect(api.updateMeCalls, 0);
    appContainer(tester).read(routerProvider).go('/settings/account');
    await tester.pumpAndSettle();

    await _openProfileSheet(tester);
    await tester.enterText(_field('昵称'), '新昵称');
    await tester.pump();
    await tester.tap(find.text('保存资料'));
    await tester.pumpAndSettle();

    expect(api.updateMeCalls, 1);
    expect(api.updatedName, '新昵称');
    expect(api.updatedEmail, isNull);
    expect(find.text('资料已保存'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing, reason: 'sheet closed');
    expect(find.text('新昵称'), findsOneWidget);
  });

  testWidgets('a save that breaks unexpectedly says so and can be tried '
      'again', (tester) async {
    final records = <(String, int, String)>[];
    AppLog.onRecord = (name, level, message) =>
        records.add((name, level, message));
    addTearDown(() => AppLog.onRecord = null);
    final api = FakeAlistenApi()
      ..updateMeError = const FormatException('broken');
    await _openSettings(
      tester,
      at: SettingsSection.account,
      api: api,
      credentials: FakeCredentialStore()..memberToken = 'stored-token',
    );

    await _openProfileSheet(tester);
    await tester.enterText(_field('昵称'), '新昵称');
    await tester.enterText(_field('Gravatar 邮箱'), 'me@example.com');
    await tester.pump();
    final reads = api.getMeCalls;
    await tester.tap(find.text('保存资料'));
    await tester.pumpAndSettle();

    // 请求可能已到达服务端，结果未知，不能提示保存失败。
    expect(find.text('结果未知，已重新同步'), findsOneWidget);
    expect(api.getMeCalls, reads + 1, reason: 'the member is read back');
    final errors = [
      for (final record in records)
        if (record.$2 >= 1000) record,
    ];
    expect(errors.map((record) => record.$1), ['alisten.settings']);
    expect(
      errors.where(
        (record) =>
            record.$3.contains('example.com') ||
            record.$3.contains('stored-token') ||
            record.$3.contains('新昵称'),
      ),
      isEmpty,
    );
    final save = tester.widget<PillButton>(
      find.widgetWithText(PillButton, '保存资料'),
    );
    expect(save.busy, isFalse);
    expect(save.onPressed, isNotNull);
  });

  testWidgets('a save whose result is unknown is a warning, and the member '
      'read back does not replace what was typed', (tester) async {
    final api = FakeAlistenApi()
      ..updateMeError = const FormatException('broken');
    await _openSettings(
      tester,
      at: SettingsSection.account,
      api: api,
      credentials: FakeCredentialStore()..memberToken = 'stored-token',
    );
    await _openProfileSheet(tester);
    await tester.enterText(_field('昵称'), '新昵称');
    await tester.enterText(_field('Gravatar 邮箱'), 'me@example.com');
    await tester.pump();
    api.getMeResult = Completer<Member>()
      ..complete(const Member(id: 'member-id', name: '服务端昵称', avatarHash: ''));

    await tester.tap(find.text('保存资料'));
    await tester.pumpAndSettle();

    expect(
      appContainer(tester).read(identityControllerProvider).member?.name,
      '服务端昵称',
    );
    expect(tester.widget<EditableText>(_field('昵称')).controller.text, '新昵称');
    expect(
      tester.widget<EditableText>(_field('Gravatar 邮箱')).controller.text,
      'me@example.com',
    );
    expect(
      find.descendant(
        of: find.byType(ToastHost),
        matching: find.byIcon(AlistenIcons.warningFill),
      ),
      findsOneWidget,
    );
  });

  testWidgets('minimize-to-tray option is hidden on phones', (tester) async {
    await _openSettings(tester, at: SettingsSection.appearance);

    expect(find.text('关闭时最小化到托盘'), findsNothing);
  });

  testWidgets(
    'on a desktop without a tray the minimize-to-tray option is hidden',
    (tester) async {
      final systemSettings = FakeSystemSettings()..trayAvailable = false;
      tester.view
        ..physicalSize = const Size(1280, 840)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpAlistenApp(tester, systemSettings: systemSettings);
      appContainer(tester).read(routerProvider).go('/settings/appearance');
      await tester.pumpAndSettle();

      expect(find.text('逐字歌词'), findsOneWidget);
      expect(find.text('关闭时最小化到托盘'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'the tray is asked about again each time the appearance settings open',
    (tester) async {
      final systemSettings = FakeSystemSettings()..trayAvailable = false;
      tester.view
        ..physicalSize = const Size(1280, 840)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpAlistenApp(tester, systemSettings: systemSettings);
      final router = appContainer(tester).read(routerProvider);
      router.go('/settings/appearance');
      await tester.pumpAndSettle();
      expect(find.text('关闭时最小化到托盘'), findsNothing);

      router.go('/settings/notifications');
      await tester.pumpAndSettle();
      systemSettings.trayAvailable = true;
      router.go('/settings/appearance');
      await tester.pumpAndSettle();

      expect(find.text('关闭时最小化到托盘'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'on a desktop with a tray the appearance settings toggle minimize-to-tray '
    'on close',
    (tester) async {
      final systemSettings = FakeSystemSettings();
      tester.view
        ..physicalSize = const Size(1280, 840)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpAlistenApp(tester, systemSettings: systemSettings);
      appContainer(tester).read(routerProvider).go('/settings/appearance');
      await tester.pumpAndSettle();

      expect(find.text('关闭时最小化到托盘'), findsOneWidget);
      expect(systemSettings.minimizeToTrayOnCloseCalls, [false]);

      await tester.tap(find.bySemanticsLabel('关闭时最小化到托盘'));
      await tester.pumpAndSettle();

      expect(
        appContainer(tester)
            .read(settingsControllerProvider)
            .value
            .minimizeToTrayOnClose,
        isTrue,
      );
      expect(systemSettings.minimizeToTrayOnCloseCalls, [false, true]);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );
}
