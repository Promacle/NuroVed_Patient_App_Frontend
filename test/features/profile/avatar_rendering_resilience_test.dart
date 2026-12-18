import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/utils/platform_file.dart';
import 'package:nuroved_patient/features/family/screens/add_family_member_screen.dart';
import 'package:nuroved_patient/features/family/screens/edit_family_member_screen.dart';
import 'package:nuroved_patient/features/family/widgets/family_member_tile.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/profile/screens/edit_profile_screen.dart';
import 'package:nuroved_patient/features/profile/widgets/profile_header.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _createValidJpeg({int width = 20, int height = 20}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(128, 128, 128));
  return Uint8List.fromList(img.encodeJpg(image, quality: 80));
}

Uint8List _createValidPng({int width = 20, int height = 20}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(128, 128, 128));
  return Uint8List.fromList(img.encodePng(image));
}

Widget wrapWithMaterial({required Widget child}) {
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
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeProfileRepository fakeRepo;
  late UserProfile testProfile;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    testProfile = const UserProfile(
      id: 'patient-uuid-1234',
      name: 'Ramesh Patel',
      email: 'ramesh.patel@example.com',
      phone: '+919876543210',
      dateOfBirth: '15/05/1980',
      gender: 'male',
      height: '172',
      weight: '70',
      bloodGroup: 'B+',
      allergies: ['Penicillin'],
      chronicConditions: ['Type 2 Diabetes'],
    );

    fakeRepo = FakeProfileRepository(
      initialProfile: testProfile,
      initialFamily: [],
    );

    ProfileController.resetForTesting(
      repository: fakeRepo,
      initialProfile: testProfile,
    );
  });

  group('SEC-06 Phase 3 — Avatar Rendering Exception Handling (F03)', () {
    testWidgets('1. Valid JPEG avatar renders normally', (tester) async {
      final validJpeg = _createValidJpeg();
      final platformFile = AppPlatformFile(
        name: 'avatar.jpg',
        bytes: validJpeg,
        size: validJpeg.length,
      );

      // Test in ProfileController / ProfileHeader
      await ProfileController.instance.updateProfile(
        testProfile,
        imageFile: platformFile,
      );
      await tester.pumpWidget(wrapWithMaterial(child: const ProfileHeader()));
      await tester.pumpAndSettle();

      expect(find.byType(Image), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Test in FamilyMemberTile
      final memberMap = {
        'id': 'fam-1',
        'name': 'Priya Patel',
        'relation': 'Daughter',
        'imageFile': platformFile,
      };
      await tester.pumpWidget(
        wrapWithMaterial(
          child: FamilyMemberTile(
            member: memberMap,
            onTap: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Image), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('2. Valid PNG avatar renders normally', (tester) async {
      final validPng = _createValidPng();
      final platformFile = AppPlatformFile(
        name: 'avatar.png',
        bytes: validPng,
        size: validPng.length,
      );

      // ProfileHeader with PNG
      await ProfileController.instance.updateProfile(
        testProfile,
        imageFile: platformFile,
      );
      await tester.pumpWidget(wrapWithMaterial(child: const ProfileHeader()));
      await tester.pumpAndSettle();

      expect(find.byType(Image), findsOneWidget);
      expect(tester.takeException(), isNull);

      // FamilyMemberTile with PNG
      final memberMap = {
        'id': 'fam-2',
        'name': 'Aarav Patel',
        'relation': 'Son',
        'imageFile': platformFile,
      };
      await tester.pumpWidget(
        wrapWithMaterial(
          child: FamilyMemberTile(
            member: memberMap,
            onTap: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(Image), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('3. Invalid image bytes render fallback UI without throwing',
        (tester) async {
      final invalidBytes = Uint8List.fromList(
        'not a real image stream at all'.codeUnits,
      );
      final invalidFile = AppPlatformFile(
        name: 'corrupt.jpg',
        bytes: invalidBytes,
        size: invalidBytes.length,
      );

      // ProfileHeader: falls back to initials "RP"
      await ProfileController.instance.updateProfile(
        testProfile,
        imageFile: invalidFile,
      );
      await tester.pumpWidget(wrapWithMaterial(child: const ProfileHeader()));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('RP'), findsOneWidget);

      // FamilyMemberTile: falls back to person icon
      final memberMap = {
        'id': 'fam-3',
        'name': 'Grandmother',
        'relation': 'Grandmother',
        'imageFile': invalidFile,
      };
      await tester.pumpWidget(
        wrapWithMaterial(
          child: FamilyMemberTile(
            member: memberMap,
            onTap: () {},
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.person), findsOneWidget);
    });

    testWidgets('4. Truncated image bytes render fallback UI without throwing',
        (tester) async {
      final validJpeg = _createValidJpeg();
      // First 10 bytes: starts with JPEG markers but cut off
      final truncatedBytes = validJpeg.sublist(0, 10);
      final truncatedFile = AppPlatformFile(
        name: 'truncated.jpg',
        bytes: truncatedBytes,
        size: truncatedBytes.length,
      );

      // ProfileHeader with truncated bytes
      await ProfileController.instance.updateProfile(
        testProfile,
        imageFile: truncatedFile,
      );
      await tester.pumpWidget(wrapWithMaterial(child: const ProfileHeader()));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('RP'), findsOneWidget);

      // EditProfileScreen with truncated bytes
      await tester.pumpWidget(
        wrapWithMaterial(
          child: EditProfileScreen(
            initialData: {
              'name': 'Ramesh Patel',
              'imageFile': truncatedFile,
            },
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.person), findsOneWidget);
    });

    testWidgets('5. Null avatar bytes render the existing placeholder',
        (tester) async {
      // 1. ProfileHeader with null imageFile
      ProfileController.resetForTesting(
        repository: fakeRepo,
        initialProfile: testProfile,
      );
      await tester.pumpWidget(wrapWithMaterial(child: const ProfileHeader()));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('RP'), findsOneWidget);

      // 2. FamilyMemberTile with null imageFile
      final memberMap = {
        'id': 'fam-4',
        'name': 'Uncle',
        'relation': 'Relative',
        'imageFile': null,
      };
      await tester.pumpWidget(
        wrapWithMaterial(
          child: FamilyMemberTile(
            member: memberMap,
            onTap: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.person), findsOneWidget);

      // 3. EditProfileScreen with null imageFile
      await tester.pumpWidget(
        wrapWithMaterial(
          child: const EditProfileScreen(
            initialData: {
              'name': 'Ramesh Patel',
              'imageFile': null,
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.person), findsOneWidget);

      // 4. AddFamilyMemberScreen initially has null imageFile
      await tester.pumpWidget(
        wrapWithMaterial(child: const AddFamilyMemberScreen()),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.person), findsOneWidget);
    });

    testWidgets(
        '6. Family member tile remains functional when avatar decoding fails',
        (tester) async {
      bool tapped = false;
      bool deleted = false;
      final badBytes = Uint8List.fromList([0xDE, 0xAD, 0xBE, 0xEF]);
      final badFile = AppPlatformFile(
        name: 'bad.jpg',
        bytes: badBytes,
        size: badBytes.length,
      );

      final memberMap = {
        'id': 'fam-5',
        'name': 'Robert Patient',
        'relation': 'Father',
        'imageFile': badFile,
      };

      await tester.pumpWidget(
        wrapWithMaterial(
          child: FamilyMemberTile(
            member: memberMap,
            onTap: () => tapped = true,
            onDelete: () => deleted = true,
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Robert Patient'), findsOneWidget);
      expect(find.text('Father'), findsOneWidget);
      expect(find.byIcon(Icons.person), findsOneWidget);

      // Tap tile
      await tester.tap(find.text('Robert Patient'));
      await tester.pump();
      expect(tapped, isTrue);

      // Tap delete icon
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      expect(deleted, isTrue);
    });

    testWidgets(
        '7. Profile header remains functional when avatar decoding fails',
        (tester) async {
      bool editPressed = false;
      final corruptBytes = Uint8List.fromList([0x00, 0x11, 0x22, 0x33, 0x44]);
      final corruptFile = AppPlatformFile(
        name: 'corrupt.png',
        bytes: corruptBytes,
        size: corruptBytes.length,
      );

      await ProfileController.instance.updateProfile(
        testProfile,
        imageFile: corruptFile,
      );

      await tester.pumpWidget(
        wrapWithMaterial(
          child: ProfileHeader(
            onEdit: () => editPressed = true,
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Ramesh Patel'), findsOneWidget);
      expect(find.text('RP'), findsOneWidget);

      // Tap the edit action on header
      await tester.tap(find.byTooltip('Edit Profile'));
      await tester.pump();
      expect(editPressed, isTrue);
    });

    testWidgets(
        '8. Edit profile screen remains usable after an image decoding failure',
        (tester) async {
      final corruptBytes = Uint8List.fromList([0xAA, 0xBB, 0xCC, 0xDD]);
      final corruptFile = AppPlatformFile(
        name: 'bad_avatar.jpg',
        bytes: corruptBytes,
        size: corruptBytes.length,
      );

      await tester.pumpWidget(
        wrapWithMaterial(
          child: EditProfileScreen(
            initialData: {
              'name': 'Ramesh Patel',
              'phone': '+919876543210',
              'email': 'ramesh@example.com',
              'imageFile': corruptFile,
            },
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.person), findsOneWidget);

      // Form remains functional: verify name field can be edited
      await tester.enterText(find.byType(TextField).first, 'Ramesh Kumar Patel');
      await tester.pump();
      expect(find.text('Ramesh Kumar Patel'), findsOneWidget);

      // Camera icon button is accessible and not obscured
      expect(find.byIcon(Icons.camera_alt), findsOneWidget);
    });

    testWidgets(
        '9. Add/edit family screens retain their normal behavior after image decoding failure',
        (tester) async {
      // 1. AddFamilyMemberScreen with normal interactive behavior
      await tester.pumpWidget(
        wrapWithMaterial(child: const AddFamilyMemberScreen()),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.person), findsOneWidget);
      expect(find.text('Add Family Profile'), findsOneWidget);

      // Interactive form test
      await tester.enterText(find.byType(TextField).first, 'Suresh Patel');
      await tester.pump();
      expect(find.text('Suresh Patel'), findsOneWidget);

      // 2. EditFamilyMemberScreen with memberData
      final corruptBytes = Uint8List.fromList([0x12, 0x34, 0x56, 0x78]);
      final corruptFile = AppPlatformFile(
        name: 'corrupted_family.jpg',
        bytes: corruptBytes,
        size: corruptBytes.length,
      );

      await tester.pumpWidget(
        wrapWithMaterial(
          child: EditFamilyMemberScreen(
            memberData: {
              'id': 'fam-6',
              'name': 'Meena Patel',
              'relation': 'Sister',
              'imageFile': corruptFile,
            },
            index: 0,
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.person), findsOneWidget);
      expect(find.text('Edit Family Profile'), findsOneWidget);

      // Interactive check on edit screen
      await tester.enterText(find.byType(TextField).first, 'Meenaben Patel');
      await tester.pump();
      expect(find.text('Meenaben Patel'), findsOneWidget);
    });
  });
}
