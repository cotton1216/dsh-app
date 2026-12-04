import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/app_info.dart';
import 'package:dsh_app/state/update_state.dart';
import 'package:dsh_app/ui/settings/about_page.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_app/update/version.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fonts.dart';

class _FixedUpdate extends AppUpdateController {
  @override
  AppUpdateState build() => const AppUpdateState(current: AppVersion(1, 0, 2, build: 42));
}

void main() {
  tearDown(() => AppLocale.use(AppLocale.zhCN));

  Future<void> pump(
    WidgetTester tester, {
    Locale locale = AppLocale.zhCN,
    Brightness brightness = Brightness.light,
    double scale = 1,
  }) async {
    AppLocale.use(locale);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 1100);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appUpdateProvider.overrideWith(_FixedUpdate.new)],
        child: MaterialApp(
          theme: withTestFonts(buildLightTheme()),
          darkTheme: withTestFonts(buildDarkTheme()),
          themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
          locale: locale,
          supportedLocales: AppLocale.supported,
          localizationsDelegates: L10n.localizationsDelegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const AboutPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final locale in AppLocale.supported) {
    for (final brightness in Brightness.values) {
      testWidgets('about page fits 360dp at 1.3x in $locale $brightness', (tester) async {
        await pump(tester, locale: locale, brightness: brightness, scale: 1.3);
        final english = locale == AppLocale.en;
        final l10n = lookupL10n(locale);
        expect(find.text(l10n.hubAbout), findsWidgets);
        expect(find.text(l10n.hubAboutDeveloper), findsOneWidget);
        expect(find.text(AppInfo.developer), findsOneWidget);
        expect(find.text('1.0.2 (42)'), findsOneWidget);
        expect(find.text(l10n.updateCheck), findsWidgets);
        expect(find.text(l10n.hubSettingsLicenses), findsOneWidget);
        expect(find.textContaining('DSH Go'), findsNothing);
        expect(tester.takeException(), isNull, reason: 'No overflow in $locale $brightness');
        final disclaimer = find.text(
          english ? 'Built on DeepSeek Harness · Unofficial DeepSeek app' : '基于 DeepSeek Harness 构建 · 非 DeepSeek 官方应用',
        );
        await tester.ensureVisible(disclaimer);
        await tester.pumpAndSettle();
        expect(disclaimer.hitTestable(), findsOneWidget);
      });
    }
  }

  testWidgets('the About text is branded and the licences row opens', (tester) async {
    await pump(tester);
    expect(find.textContaining('如意AI 是面向手机端的智能体客户端'), findsOneWidget);
    final licenses = lookupL10n(AppLocale.zhCN).hubSettingsLicenses;
    await tester.ensureVisible(find.text(licenses));
    await tester.pumpAndSettle();
    await tester.tap(find.text(licenses));
    await tester.pumpAndSettle();
    expect(find.byType(LicensePage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
