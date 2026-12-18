import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/features/profile/screens/edit_profile_screen.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';

Widget wrapWithMaterial(Widget child) {
  return MaterialApp(
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: const [
      Locale('en'),
      Locale('gu'),
      Locale('hi'),
    ],
    home: Scaffold(body: child),
  );
}

void main() {
  group('EditProfileScreen Gender Dropdown Assertion Tests', () {
    testWidgets('1. Existing profile with "Male" renders dropdown without assertion crash',
        (tester) async {
      await tester.pumpWidget(
        wrapWithMaterial(
          const EditProfileScreen(
            initialData: {
              'name': 'Test Patient',
              'gender': 'Male',
              'blood': 'O+',
            },
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);

      final dropdownFinder = find.byType(DropdownButton<String>);
      expect(dropdownFinder, findsAtLeastNWidgets(1));

      final genderDropdown = tester.widget<DropdownButton<String>>(dropdownFinder.first);
      expect(genderDropdown.value, equals('Male'));
    });

    testWidgets('2. Existing profile with "Female" renders dropdown without assertion crash',
        (tester) async {
      await tester.pumpWidget(
        wrapWithMaterial(
          const EditProfileScreen(
            initialData: {
              'name': 'Test Patient',
              'gender': 'Female',
              'blood': 'B+',
            },
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);

      final dropdownFinder = find.byType(DropdownButton<String>);
      final genderDropdown = tester.widget<DropdownButton<String>>(dropdownFinder.first);
      expect(genderDropdown.value, equals('Female'));
    });

    testWidgets('3. Existing profile with lowercase "male" normalizes to "Male" safely',
        (tester) async {
      await tester.pumpWidget(
        wrapWithMaterial(
          const EditProfileScreen(
            initialData: {
              'name': 'Test Patient',
              'gender': 'male',
              'blood': 'A+',
            },
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);

      final dropdownFinder = find.byType(DropdownButton<String>);
      final genderDropdown = tester.widget<DropdownButton<String>>(dropdownFinder.first);
      expect(genderDropdown.value, equals('Male'));
    });

    testWidgets('4. Existing profile with lowercase "female" normalizes to "Female" safely',
        (tester) async {
      await tester.pumpWidget(
        wrapWithMaterial(
          const EditProfileScreen(
            initialData: {
              'name': 'Test Patient',
              'gender': 'female',
              'blood': 'AB+',
            },
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);

      final dropdownFinder = find.byType(DropdownButton<String>);
      final genderDropdown = tester.widget<DropdownButton<String>>(dropdownFinder.first);
      expect(genderDropdown.value, equals('Female'));
    });

    testWidgets('5. Null, empty, or "Not provided" gender safely displays placeholder hint without crash',
        (tester) async {
      // Test null
      await tester.pumpWidget(
        wrapWithMaterial(
          const EditProfileScreen(
            initialData: {
              'name': 'New Patient',
              'gender': null,
            },
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      var genderDropdown = tester.widget<DropdownButton<String>>(
        find.byType(DropdownButton<String>).first,
      );
      expect(genderDropdown.value, isNull);
      expect(genderDropdown.hint, isNotNull);

      // Test empty string
      await tester.pumpWidget(
        wrapWithMaterial(
          const EditProfileScreen(
            initialData: {
              'name': 'New Patient',
              'gender': '',
            },
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      genderDropdown = tester.widget<DropdownButton<String>>(
        find.byType(DropdownButton<String>).first,
      );
      expect(genderDropdown.value, isNull);
      expect(genderDropdown.hint, isNotNull);

      // Test "Not provided"
      await tester.pumpWidget(
        wrapWithMaterial(
          const EditProfileScreen(
            initialData: {
              'name': 'New Patient',
              'gender': 'Not provided',
            },
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      genderDropdown = tester.widget<DropdownButton<String>>(
        find.byType(DropdownButton<String>).first,
      );
      expect(genderDropdown.value, isNull);
      expect(genderDropdown.hint, isNotNull);
    });

    testWidgets('6. Unexpected legacy gender value (e.g. "Non-binary") is preserved and selectable',
        (tester) async {
      await tester.pumpWidget(
        wrapWithMaterial(
          const EditProfileScreen(
            initialData: {
              'name': 'Custom Patient',
              'gender': 'Non-binary',
              'blood': 'O-',
            },
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);

      final dropdownFinder = find.byType(DropdownButton<String>);
      final genderDropdown = tester.widget<DropdownButton<String>>(dropdownFinder.first);
      expect(genderDropdown.value, equals('Non-binary'));

      final values = genderDropdown.items!.map((e) => e.value).toList();
      expect(values, containsAll(['Male', 'Female', 'Other', 'Non-binary']));
    });

    testWidgets('7. Dropdown items contain no duplicates under any configuration',
        (tester) async {
      await tester.pumpWidget(
        wrapWithMaterial(
          const EditProfileScreen(
            initialData: {
              'name': 'Test Patient',
              'gender': 'Male',
              'blood': 'B+',
            },
          ),
        ),
      );
      await tester.pump();

      final dropdownWidgets = tester.widgetList<DropdownButton<String>>(
        find.byType(DropdownButton<String>),
      );

      for (final dropdown in dropdownWidgets) {
        final itemValues = dropdown.items!.map((e) => e.value).toList();
        expect(itemValues.length, equals(itemValues.toSet().length),
            reason: 'Dropdown items must be strictly unique');
      }
    });

    testWidgets('8. User can interactively select Male and Female without error',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        wrapWithMaterial(
          const EditProfileScreen(
            initialData: {
              'name': 'Interactive Patient',
              'gender': 'Male',
              'blood': 'O+',
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final genderDropdown = find.byType(DropdownButton<String>).first;
      expect(tester.widget<DropdownButton<String>>(genderDropdown).value, equals('Male'));

      // Open dropdown and select Female
      await tester.tap(genderDropdown);
      await tester.pumpAndSettle();

      final femaleItem = find.text('Female').last;
      await tester.tap(femaleItem);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(tester.widget<DropdownButton<String>>(genderDropdown).value, equals('Female'));

      // Open dropdown and select Male
      await tester.tap(genderDropdown);
      await tester.pumpAndSettle();

      final maleItem = find.text('Male').last;
      await tester.tap(maleItem);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(tester.widget<DropdownButton<String>>(genderDropdown).value, equals('Male'));
    });

    testWidgets('9. Regression A: Untouched null gender preserves exact null value on save',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      Map<String, dynamic>? savedResult;

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en')],
          home: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                savedResult = await Navigator.push<Map<String, dynamic>>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const EditProfileScreen(
                      initialData: {
                        'name': 'Null Gender User',
                        'email': 'null.gender@example.com',
                        'gender': null,
                        'blood': 'O+',
                      },
                    ),
                  ),
                );
              },
              child: const Text('Open Edit Profile'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Edit Profile
      await tester.tap(find.text('Open Edit Profile'));
      await tester.pumpAndSettle();

      // Save without touching gender
      final saveBtn = find.widgetWithText(ElevatedButton, 'Save');
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(savedResult, isNotNull);
      // Confirmed: exact null value is preserved, NOT converted to 'Not provided' or 'Male'
      expect(savedResult!.containsKey('gender'), isTrue);
      expect(savedResult!['gender'], isNull);
    });

    testWidgets('10. Regression B: Untouched empty string "" gender preserves exact "" value on save',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      Map<String, dynamic>? savedResult;

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en')],
          home: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                savedResult = await Navigator.push<Map<String, dynamic>>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const EditProfileScreen(
                      initialData: {
                        'name': 'Empty Gender User',
                        'email': 'empty.gender@example.com',
                        'gender': '',
                        'blood': 'A+',
                      },
                    ),
                  ),
                );
              },
              child: const Text('Open Edit Profile'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Edit Profile
      await tester.tap(find.text('Open Edit Profile'));
      await tester.pumpAndSettle();

      // Save without touching gender
      final saveBtn = find.widgetWithText(ElevatedButton, 'Save');
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(savedResult, isNotNull);
      // Confirmed: exact empty string is preserved, NOT converted to 'Not provided' or 'Male'
      expect(savedResult!['gender'], equals(''));
    });

    testWidgets('11. Regression C: Untouched "Not provided" gender preserves exact "Not provided" value on save',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      Map<String, dynamic>? savedResult;

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en')],
          home: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                savedResult = await Navigator.push<Map<String, dynamic>>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const EditProfileScreen(
                      initialData: {
                        'name': 'Not Provided User',
                        'email': 'notprovided.gender@example.com',
                        'gender': 'Not provided',
                        'blood': 'B+',
                      },
                    ),
                  ),
                );
              },
              child: const Text('Open Edit Profile'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Edit Profile
      await tester.tap(find.text('Open Edit Profile'));
      await tester.pumpAndSettle();

      // Save without touching gender
      final saveBtn = find.widgetWithText(ElevatedButton, 'Save');
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(savedResult, isNotNull);
      // Confirmed: exact "Not provided" value is preserved, NOT converted to 'Male'
      expect(savedResult!['gender'], equals('Not provided'));
    });

    testWidgets('12. Intentionally selecting gender updates value and persists upon save',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      Map<String, dynamic>? savedResult;

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en')],
          home: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                savedResult = await Navigator.push<Map<String, dynamic>>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const EditProfileScreen(
                      initialData: {
                        'name': 'Intentional User',
                        'email': 'intentional@example.com',
                        'gender': 'Not provided',
                        'blood': 'O+',
                      },
                    ),
                  ),
                );
              },
              child: const Text('Open Edit Profile'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Edit Profile
      await tester.tap(find.text('Open Edit Profile'));
      await tester.pumpAndSettle();

      // Touch gender dropdown and select Female
      final genderDropdown = find.byType(DropdownButton<String>).first;
      await tester.tap(genderDropdown);
      await tester.pumpAndSettle();

      final femaleItem = find.text('Female').last;
      await tester.tap(femaleItem);
      await tester.pumpAndSettle();

      // Save
      final saveBtn = find.widgetWithText(ElevatedButton, 'Save');
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(savedResult, isNotNull);
      // Confirmed: gender is updated to 'Female'
      expect(savedResult!['gender'], equals('Female'));
    });
  });
}
