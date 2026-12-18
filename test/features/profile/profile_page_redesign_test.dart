import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/app/app_router.dart';
import 'package:nuroved_patient/core/models/family_member.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/core/services/platform_share_service.dart';
import 'package:nuroved_patient/features/auth/controllers/auth_controller.dart';
import 'package:nuroved_patient/features/family/widgets/family_care_qr_card.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/profile/screens/profile_screen.dart';
import 'package:nuroved_patient/features/profile/widgets/nuroved_id_card.dart';
import 'package:nuroved_patient/features/profile/widgets/profile_header.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeProfileRepository fakeRepo;
  late UserProfile testProfile;
  late AuthController authController;
  String? mockClipboardText;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PlatformShareService.testShareHandler = null;
    mockClipboardText = null;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (MethodCall call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map?;
        mockClipboardText = args?['text']?.toString();
        return null;
      }
      if (call.method == 'Clipboard.getData') {
        return {'text': mockClipboardText};
      }
      return null;
    });

    testProfile = const UserProfile(
      id: 'patient-uuid-88214402',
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
      initialFamily: [
        const FamilyMember(
          id: 'fam-member-1',
          name: 'Priya Patel',
          relation: 'Daughter',
        ),
      ],
    );

    ProfileController.resetForTesting(
      repository: fakeRepo,
      initialProfile: testProfile,
      initialFamily: [
        const FamilyMember(
          id: 'fam-member-1',
          name: 'Priya Patel',
          relation: 'Daughter',
        ),
      ],
    );

    authController = AuthController(authRepository: FakeAuthRepository());
  });

  Widget buildTestWidget({
    Locale locale = const Locale('en'),
    NavigatorObserver? navigatorObserver,
  }) {
    return ChangeNotifierProvider<AuthController>.value(
      value: authController,
      child: MaterialApp(
        locale: locale,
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
        navigatorObservers: navigatorObserver != null ? [navigatorObserver] : [],
        onGenerateRoute: (settings) {
          if (settings.name == AppRouter.familyProfiles) {
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => const Scaffold(body: Text('Family Profiles Screen')),
            );
          }
          if (settings.name == AppRouter.access) {
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => const Scaffold(body: Text('Care Access Screen')),
            );
          }
          if (settings.name == AppRouter.appSettings) {
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => const Scaffold(body: Text('App Settings Screen')),
            );
          }
          if (settings.name == AppRouter.dataPrivacy) {
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => const Scaffold(body: Text('Data Privacy Screen')),
            );
          }
          if (settings.name == AppRouter.customerSupport) {
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => const Scaffold(body: Text('Customer Support Screen')),
            );
          }
          if (settings.name == AppRouter.reportProblem) {
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => const Scaffold(body: Text('Report Problem Screen')),
            );
          }
          if (settings.name == AppRouter.settingsRoute) {
            return MaterialPageRoute(
              settings: settings,
              builder: (_) => const Scaffold(body: Text('Settings Screen')),
            );
          }
          return MaterialPageRoute(
            settings: settings,
            builder: (_) => const ProfileScreen(),
          );
        },
        home: const ProfileScreen(),
      ),
    );
  }

  group('Task 3: NuroVed ID Prominent Card & Integrity', () {
    testWidgets('1. Displays authenticated user unique NuroVed ID correctly', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Verify My NuroVed ID card is rendered
      expect(find.byType(NurovedIdCard), findsOneWidget);
      expect(find.text('My NuroVed ID'), findsOneWidget);

      // Verify authenticated user's actual NuroVed ID is displayed
      final expectedId = testProfile.nurovedId;
      expect(find.text(expectedId), findsOneWidget);

      // Verify explanatory text
      expect(
        find.textContaining(
          'Share your NuroVed ID with family members so they can find you',
        ),
        findsOneWidget,
      );
    });

    testWidgets('2. Copy ID action sets clipboard and shows feedback', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Tap Copy ID
      final copyBtn = find.text('Copy ID');
      expect(copyBtn, findsOneWidget);
      await tester.tap(copyBtn);
      await tester.pumpAndSettle();

      // Check feedback SnackBar
      expect(find.text('NuroVed ID copied to clipboard'), findsOneWidget);

      // Verify clipboard data
      expect(mockClipboardText, testProfile.nurovedId);
    });

    testWidgets('3. Share ID action formats message and invokes share service', (
      tester,
    ) async {
      String? sharedMessage;
      String? sharedSubject;

      PlatformShareService.testShareHandler = (text, subject) async {
        sharedMessage = text;
        sharedSubject = subject;
        return ShareOutcome.shared;
      };

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Tap Share ID
      final shareBtn = find.text('Share ID');
      expect(shareBtn, findsOneWidget);
      await tester.tap(shareBtn);
      await tester.pumpAndSettle();

      // Verify shared text content
      expect(sharedMessage, isNotNull);
      expect(sharedMessage, contains(testProfile.nurovedId));
      expect(sharedSubject, contains(testProfile.nurovedId));
    });

    testWidgets('4. QR Code shortcut opens modal sheet with FamilyCareQrCard', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Tap QR Code button on ID card
      final qrBtn = find.text('QR Code');
      expect(qrBtn, findsOneWidget);
      await tester.tap(qrBtn);
      await tester.pumpAndSettle();

      // Verify FamilyCareQrCard is rendered inside bottom sheet
      expect(find.byType(FamilyCareQrCard), findsOneWidget);
      expect(find.text(testProfile.name), findsWidgets);
      expect(find.text(testProfile.nurovedId), findsWidgets);

      // Verify button navigating to Family Connections
      expect(find.text('My Family Connections'), findsOneWidget);
    });
  });

  group('Task 3: Profile Header Redesign', () {
    testWidgets('5. Renders initials avatar, name, contact info, and badge', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Header component
      expect(find.byType(ProfileHeader), findsOneWidget);

      // Initials "RP" for Ramesh Patel
      expect(find.text('RP'), findsOneWidget);

      // Display name and email
      expect(find.text('Ramesh Patel'), findsWidgets);
      expect(find.text('ramesh.patel@example.com'), findsOneWidget);

      // Primary Patient Account badge
      expect(find.text('Primary Patient Account'), findsOneWidget);

      // Settings gear icon meets accessibility bounds
      final settingsIcon = find.bySemanticsLabel('Settings');
      expect(settingsIcon, findsOneWidget);
      final size = tester.getSize(settingsIcon);
      expect(size.width, greaterThanOrEqualTo(48.0));
      expect(size.height, greaterThanOrEqualTo(48.0));
    });
  });

  group('Task 3: Organized Sections & Navigation', () {
    testWidgets('6. Navigates to Family Profiles, Care Access, and Settings', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // 1. Family Care Connections tile
      final familyTile = find.text('Family Care Connections');
      await tester.ensureVisible(familyTile);
      await tester.pumpAndSettle();
      await tester.tap(familyTile);
      await tester.pumpAndSettle();
      expect(find.text('Family Profiles Screen'), findsOneWidget);

      // Pop back
      final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
      navigator.pop();
      await tester.pumpAndSettle();

      // 2. Care Access tile
      final careAccessTile = find.text('Care Access');
      await tester.ensureVisible(careAccessTile);
      await tester.pumpAndSettle();
      await tester.tap(careAccessTile);
      await tester.pumpAndSettle();
      expect(find.text('Care Access Screen'), findsOneWidget);

      // Pop back
      navigator.pop();
      await tester.pumpAndSettle();

      // 3. Emergency Medical Card tile switches to emergency card
      final emergencyTile = find.text('Emergency Medical Card');
      await tester.ensureVisible(emergencyTile);
      await tester.pumpAndSettle();
      await tester.tap(emergencyTile);
      await tester.pumpAndSettle();

      // Emergency red card is now active
      expect(find.text('Emergency Card'), findsOneWidget);
    });

    testWidgets('7. Duplicate settings options are removed from Profile page and accessible via Settings header action', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Duplicate settings options should NOT be directly on the Profile page
      expect(find.text('Preferences'), findsNothing);
      expect(find.text('Language'), findsNothing);
      expect(find.text('App Settings'), findsNothing);
      expect(find.text('Data Privacy'), findsNothing);

      // Verify header settings button navigates to dedicated Settings screen
      final settingsIcon = find.bySemanticsLabel('Settings');
      expect(settingsIcon, findsOneWidget);
      await tester.tap(settingsIcon);
      await tester.pumpAndSettle();

      expect(find.text('Settings Screen'), findsOneWidget);
    });

    testWidgets('8. Privacy Policy and Terms of Service dialogs open cleanly', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      // Privacy Policy
      final privacyTile = find.text('Privacy Policy');
      await tester.ensureVisible(privacyTile);
      await tester.pumpAndSettle();
      await tester.tap(privacyTile);
      await tester.pumpAndSettle();
      expect(find.text('Privacy Policy'), findsWidgets);
      expect(find.textContaining('Patient Data Sovereignty'), findsOneWidget);

      // Close dialog
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Terms of Service
      final termsTile = find.text('Terms of Service');
      await tester.ensureVisible(termsTile);
      await tester.pumpAndSettle();
      await tester.tap(termsTile);
      await tester.pumpAndSettle();
      expect(find.text('Terms of Service'), findsWidgets);
      expect(find.textContaining('Continuity of Care Companion'), findsOneWidget);

      // Close dialog
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
    });

    testWidgets('9. Logout button shows confirmation dialog before logging out', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      final logoutBtn = find.text('Log Out');
      await tester.ensureVisible(logoutBtn);
      await tester.pumpAndSettle();
      await tester.tap(logoutBtn);
      await tester.pumpAndSettle();

      // Confirmation dialog
      expect(find.text('Log Out?'), findsOneWidget);
      expect(
        find.text('Are you sure you want to log out of your NuroVed account?'),
        findsOneWidget,
      );

      // Cancel button dismisses without logging out
      final cancelBtn = find.text('Cancel');
      await tester.tap(cancelBtn);
      await tester.pumpAndSettle();
      expect(find.text('Log Out?'), findsNothing);
      expect(ProfileController.instance.profile.id, testProfile.id);
    });
  });

  group('Task 3: Responsive Layout & Accessibility', () {
    testWidgets('10. Renders without overflow on narrow 320px screen', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320 * 2, 568 * 2);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(buildTestWidget());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('11. Renders under 2.0x text scaling without crash', (
      tester,
    ) async {
      FlutterErrorDetails? caughtDetails;
      final originalOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        caughtDetails = details;
      };

      tester.view.physicalSize = const Size(390 * 2, 844 * 2);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        FlutterError.onError = originalOnError;
      });

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
          child: buildTestWidget(),
        ),
      );
      await tester.pumpAndSettle();

      expect(caughtDetails, isNull);
    });
  });

  group('Task 3: Multi-Locale Support', () {
    testWidgets('12. Renders accurately in Gujarati', (tester) async {
      await tester.pumpWidget(buildTestWidget(locale: const Locale('gu')));
      await tester.pumpAndSettle();

      expect(find.text('મારો NuroVed ID'), findsOneWidget);
      expect(find.text('ID કૉપિ કરો'), findsOneWidget);
      expect(find.text('ID શેર કરો'), findsOneWidget);
      expect(find.text('પ્રાથમિક દર્દી ખાતું'), findsOneWidget);
      expect(find.text('વ્યક્તિગત માહિતી'), findsOneWidget);
      expect(find.text('કુટુંબ અને સંભાળ'), findsOneWidget);
    });

    testWidgets('13. Renders accurately in Hindi', (tester) async {
      await tester.pumpWidget(buildTestWidget(locale: const Locale('hi')));
      await tester.pumpAndSettle();

      expect(find.text('मेरा NuroVed ID'), findsOneWidget);
      expect(find.text('ID कॉपी करें'), findsOneWidget);
      expect(find.text('ID शेयर करें'), findsOneWidget);
      expect(find.text('प्राथमिक रोगी खाता'), findsOneWidget);
      expect(find.text('व्यक्तिगत जानकारी'), findsOneWidget);
      expect(find.text('परिवार और देखभाल'), findsOneWidget);
    });
  });
}
