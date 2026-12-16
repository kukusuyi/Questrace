import 'package:questrace_flutter/shared/widgets/app_dropdown.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:questrace_flutter/app/app_theme.dart';
import 'package:questrace_flutter/features/profile/profile_card.dart';
import 'package:questrace_flutter/shared/models/classification.dart';
import 'package:questrace_flutter/shared/widgets/subject_picker.dart';

void main() {
  for (final width in [820.0, 390.0]) {
    testWidgets('dropdowns match their fields at width $width', (tester) async {
      tester.view.physicalSize = Size(width, 1180);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            userProfileProvider.overrideWith(
              (ref) async => {
                'education_stage': 'university',
                'username': 'test',
              },
            ),
            subjectCatalogProvider.overrideWith((ref) async => []),
          ],
          child: MaterialApp(
            theme: buildAppTheme(
              brightness: width == 820 ? Brightness.light : Brightness.dark,
            ),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: 384,
                  child: Column(
                    children: [
                      const ProfileCard(),
                      AppDropdown<int>(
                        compact: true,
                        value: 10,
                        items: [
                          for (final size in [10, 100])
                            DropdownMenuItem(
                              value: size,
                              child: Text('$size 题'),
                            ),
                        ],
                        onChanged: (_) {},
                      ),
                      SubjectPicker(
                        value: const Classification(),
                        chapter: '',
                        filter: true,
                        onChanged: (_, _) {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> check(Finder field, Finder menu) async {
        final anchor = tester.getRect(field);
        await tester.tap(field);
        await tester.pumpAndSettle();
        final popup = tester.getRect(menu);
        expect(popup.top, greaterThanOrEqualTo(anchor.bottom));
        expect(popup.left, closeTo(anchor.left, 0.5));
        expect(popup.right, closeTo(anchor.right, 0.5));
        await tester.tapAt(const Offset(2, 1000));
        await tester.pumpAndSettle();
      }

      await check(
        find.byType(AppDropdown<String>).first,
        find.byType(ListView),
      );
      await check(find.byType(AppDropdown<int>), find.byType(ListView));
      await check(find.byType(AppDropdown<String>).last, find.byType(ListView));
    });
  }
}
