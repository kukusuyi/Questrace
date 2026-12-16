import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:questrace_flutter/core/storage/app_settings_controller.dart';
import 'package:questrace_flutter/core/storage/key_value_store.dart';
import 'package:questrace_flutter/core/network/server_capabilities.dart';
import 'package:questrace_flutter/features/auth/auth_page.dart';
import 'package:questrace_flutter/features/profile/profile_card.dart';
import 'package:questrace_flutter/features/settings/settings_page.dart';
import 'package:questrace_flutter/shared/widgets/lan_computer_picker.dart';

class TestSettings extends AppSettingsController {
  @override
  AppSettings build() =>
      const AppSettings(apiBaseUrlOverride: 'http://old:8080');
  void switchTo(String url) => state = AppSettings(apiBaseUrlOverride: url);
}

void main() {
  for (final auth in [true, false]) {
    testWidgets(
      '${auth ? "login" : "settings"} follows active address without overwriting edits',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            appSettingsControllerProvider.overrideWith(TestSettings.new),
            serverCapabilitiesProvider.overrideWith((ref) async => {}),
            userProfileProvider.overrideWith(
              (ref) async => {'username': 'test'},
            ),
          ],
        );
        addTearDown(container.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: auth ? const AuthPage() : const SettingsPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(auth ? '更换' : '电脑连接'));
        await tester.pumpAndSettle();
        final field = find.widgetWithText(TextField, '电脑服务地址');
        expect(
          tester.widget<TextField>(field).controller!.text,
          'http://old:8080',
        );
        await tester.ensureVisible(field);
        await tester.enterText(field, 'http://unfinished');
        await tester.pump();
        expect(
          tester.widget<TextField>(field).controller!.text,
          'http://unfinished',
        );
        (container.read(appSettingsControllerProvider.notifier) as TestSettings)
            .switchTo('https://new:9443');
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(field).controller!.text,
          'https://new:9443',
        );
        // Also cover choosing the already-active server after an unsaved edit.
        await tester.enterText(field, 'http://unfinished');
        tester
            .widget<LanComputerPicker>(find.byType(LanComputerPicker))
            .onConnected!();
        await tester.pumpAndSettle();
        if (auth) {
          expect(find.text('当前电脑'), findsOneWidget);
          expect(find.text('https://new:9443'), findsOneWidget);
          await tester.tap(find.text('更换'));
          await tester.pumpAndSettle();
        }
        expect(
          tester.widget<TextField>(field).controller!.text,
          'https://new:9443',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
