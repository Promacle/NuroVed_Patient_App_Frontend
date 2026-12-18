import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:nuroved_patient/core/models/family_connection_request.dart';
import 'package:nuroved_patient/core/models/family_member.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/models/user_public_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';
import 'package:nuroved_patient/features/family/controllers/family_controller.dart';
import 'package:nuroved_patient/features/family/screens/family_profile_screen.dart';
import 'package:nuroved_patient/features/family/widgets/family_care_qr_card.dart';
import 'package:nuroved_patient/features/family/widgets/family_care_qr_scanner_view.dart';
import 'package:nuroved_patient/features/family/widgets/find_by_user_id_view.dart';
import 'package:nuroved_patient/features/family/widgets/reciprocal_consent_sheet.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget createLocalizedTestWidget({
  required Widget child,
  Locale locale = const Locale('en'),
  Size surfaceSize = const Size(390, 844),
  double textScaleFactor = 1.0,
}) {
  return MaterialApp(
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
    home: MediaQuery(
      data: MediaQueryData(
        size: surfaceSize,
        textScaler: TextScaler.linear(textScaleFactor),
      ),
      child: child,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeProfileRepository fakeRepo;
  late UserProfile primaryUser;
  late UserProfile rameshUser;
  late UserProfile priyaUser;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MobileScannerController.resetPlatformSessionOwner();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
      (MethodCall methodCall) async {
        switch (methodCall.method) {
          case 'state':
            return 1; // authorized
          case 'request':
            return true;
          case 'start':
            return {
              'textureId': 1,
              'numberOfCameras': 2,
              'cameraDirection': 0,
              'currentTorchState': 0,
              'size': {'width': 1080.0, 'height': 1920.0},
              'handlesCropAndRotation': true,
              'naturalDeviceOrientation': 'PORTRAIT_UP',
              'sensorOrientation': 90,
            };
          case 'stop':
          case 'pause':
          case 'toggleTorch':
          case 'resetScale':
          case 'setScale':
            return null;
          default:
            return null;
        }
      },
    );

    primaryUser = const UserProfile(
      id: '11110001-0000-4000-8000-000000000001',
      name: 'John Patient',
      email: 'john@example.com',
      phone: '+919876543210',
      dateOfBirth: '10/10/1985',
      gender: 'Male',
      height: '178',
      weight: '75',
      bloodGroup: 'B+',
      allergies: ['Dust'],
      chronicConditions: ['Type 2 Diabetes'],
    );

    rameshUser = const UserProfile(
      id: '88214402-1234-4000-8000-000000001234',
      name: 'Ramesh Patel',
      email: 'ramesh.patel@example.com',
      phone: '+919876543220',
      dateOfBirth: '15/08/1958',
      gender: 'Male',
      height: '172',
      weight: '70',
      bloodGroup: 'B+',
      allergies: ['Peanuts'],
      chronicConditions: ['Hypertension'],
    );

    priyaUser = const UserProfile(
      id: '56789abc-5678-4000-8000-000000005678',
      name: 'Priya Sharma',
      email: 'priya.sharma@example.com',
      phone: '+919876543221',
      dateOfBirth: '22/04/1985',
      gender: 'Female',
      height: '165',
      weight: '58',
      bloodGroup: 'O+',
      allergies: [],
      chronicConditions: [],
    );

    fakeRepo = FakeProfileRepository(
      initialProfile: primaryUser,
      initialFamily: [],
      initialRegisteredUsers: [rameshUser, priyaUser],
    );

    ProfileController.resetForTesting(
      repository: fakeRepo,
      initialProfile: primaryUser,
      initialFamily: [],
    );
  });

  tearDown(() {
    MobileScannerController.resetPlatformSessionOwner();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
      null,
    );
  });

  group('Family Care Connection — User Lookup & Validation', () {
    test('lookupUserByNurovedId finds registered account without leaking health data', () async {
      final familyCtrl = FamilyController();

      // Lookup Ramesh Patel by NuroVed ID
      final result = await familyCtrl.lookupUserByNurovedId(rameshUser.nurovedId);

      expect(result.isSuccess, isTrue);
      final profile = result.dataOrNull!;
      expect(profile.displayName, 'Ramesh Patel');
      expect(profile.nurovedId, rameshUser.nurovedId);
      expect(profile.userId, rameshUser.id);
      // Ensure private medical data is not exposed
      final map = profile.toMap();
      expect(map.containsKey('allergies'), isFalse);
      expect(map.containsKey('chronic_conditions'), isFalse);
      expect(map.containsKey('phone'), isFalse);
    });

    test('lookupUserByNurovedId returns null for unregistered ID', () async {
      final familyCtrl = FamilyController();
      final result = await familyCtrl.lookupUserByNurovedId('NV-9999-9999');

      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull, isNull);
    });

    test('lookupUserByNurovedId resolves self account', () async {
      final familyCtrl = FamilyController();
      final result = await familyCtrl.lookupUserByNurovedId(primaryUser.nurovedId);

      expect(result.isSuccess, isTrue);
      expect(result.dataOrNull?.userId, primaryUser.id);
    });
  });

  group('Family Care Connection — Request Rules & Safeguards', () {
    test('sending connection request creates pending outgoing request', () async {
      final familyCtrl = FamilyController();

      final result = await familyCtrl.sendConnectionRequest(
        recipientNurovedId: rameshUser.nurovedId,
        relation: 'Father',
      );

      expect(result.isSuccess, isTrue);
      final request = result.dataOrNull!;
      expect(request.senderId, primaryUser.id);
      expect(request.recipientId, rameshUser.id);
      expect(request.relation, 'Father');
      expect(request.status, ConnectionRequestStatus.pending);

      // Appears in outgoing requests
      expect(familyCtrl.outgoingRequests.length, 1);
      expect(familyCtrl.outgoingRequests.first.id, request.id);
    });

    test('cannot send connection request to own account', () async {
      final familyCtrl = FamilyController();

      final result = await familyCtrl.sendConnectionRequest(
        recipientNurovedId: primaryUser.nurovedId,
        relation: 'Self',
      );

      expect(result.isFailure, isTrue);
      expect(
        result.failureOrNull?.message,
        contains('cannot send a connection request to your own account'),
      );
      expect(familyCtrl.outgoingRequests.isEmpty, isTrue);
    });

    test('cannot send duplicate pending connection request', () async {
      final familyCtrl = FamilyController();

      // Send first request
      final first = await familyCtrl.sendConnectionRequest(
        recipientNurovedId: rameshUser.nurovedId,
        relation: 'Father',
      );
      expect(first.isSuccess, isTrue);

      // Attempt second request to same user
      final second = await familyCtrl.sendConnectionRequest(
        recipientNurovedId: rameshUser.nurovedId,
        relation: 'Father',
      );

      expect(second.isFailure, isTrue);
      expect(
        second.failureOrNull?.message,
        contains('already pending'),
      );
      expect(familyCtrl.outgoingRequests.length, 1);
    });

    test('cannot send request to already connected family member', () async {
      final familyCtrl = FamilyController();

      // Add Ramesh as already connected member
      await ProfileController.instance.addFamilyMember(
        FamilyMember(
          id: rameshUser.id,
          name: rameshUser.name,
          relation: 'Father',
        ),
      );

      final result = await familyCtrl.sendConnectionRequest(
        recipientNurovedId: rameshUser.nurovedId,
        relation: 'Father',
      );

      expect(result.isFailure, isTrue);
      expect(
        result.failureOrNull?.message,
        contains('already connected'),
      );
    });

    test('cancelling outgoing request marks status as cancelled', () async {
      final familyCtrl = FamilyController();

      final sent = await familyCtrl.sendConnectionRequest(
        recipientNurovedId: priyaUser.nurovedId,
        relation: 'Sister',
      );
      expect(sent.isSuccess, isTrue);
      final reqId = sent.dataOrNull!.id;

      final cancelRes = await familyCtrl.cancelConnectionRequest(reqId);
      expect(cancelRes.isSuccess, isTrue);

      final updated = familyCtrl.outgoingRequests.firstWhere((r) => r.id == reqId);
      expect(updated.status, ConnectionRequestStatus.cancelled);
    });
  });

  group('Family Care Connection — Mutual Consent Acceptance & Rejection', () {
    test('accepting incoming request requires reciprocal relation and establishes mutual connection', () async {
      final familyCtrl = FamilyController();

      // Simulate incoming request from Ramesh to PrimaryUser
      final incoming = FamilyConnectionRequest(
        id: 'req-incoming-101',
        senderId: rameshUser.id,
        senderName: rameshUser.name,
        senderNurovedId: rameshUser.nurovedId,
        recipientId: primaryUser.id,
        recipientName: primaryUser.name,
        recipientNurovedId: primaryUser.nurovedId,
        relation: 'Father',
        status: ConnectionRequestStatus.pending,
        createdAt: DateTime.now(),
      );

      fakeRepo.addConnectionRequestForTest(incoming);
      await familyCtrl.loadConnectionRequests();

      expect(familyCtrl.incomingRequests.length, 1);
      expect(familyCtrl.pendingIncomingCount, 1);

      // PrimaryUser accepts with reciprocal relation "Son"
      final acceptResult = await familyCtrl.acceptConnectionRequest(
        'req-incoming-101',
        reciprocalRelation: 'Son',
      );

      expect(acceptResult.isSuccess, isTrue);
      final member = acceptResult.dataOrNull!;
      expect(member.id, rameshUser.id);
      expect(member.name, rameshUser.name);
      expect(member.relation, 'Son');

      // Connected in family members list
      expect(familyCtrl.typedMembers.any((m) => m.id == rameshUser.id), isTrue);

      // Request status is accepted and pending badge is cleared
      final reqAfter = familyCtrl.incomingRequests.firstWhere((r) => r.id == 'req-incoming-101');
      expect(reqAfter.status, ConnectionRequestStatus.accepted);
      expect(familyCtrl.pendingIncomingCount, 0);
    });

    test('rejecting incoming request marks status as rejected without establishing connection', () async {
      final familyCtrl = FamilyController();

      final incoming = FamilyConnectionRequest(
        id: 'req-incoming-102',
        senderId: priyaUser.id,
        senderName: priyaUser.name,
        senderNurovedId: priyaUser.nurovedId,
        recipientId: primaryUser.id,
        recipientName: primaryUser.name,
        recipientNurovedId: primaryUser.nurovedId,
        relation: 'Spouse',
        status: ConnectionRequestStatus.pending,
        createdAt: DateTime.now(),
      );

      fakeRepo.addConnectionRequestForTest(incoming);
      await familyCtrl.loadConnectionRequests();

      final rejectResult = await familyCtrl.rejectConnectionRequest('req-incoming-102');
      expect(rejectResult.isSuccess, isTrue);

      // Not added to connected family members
      expect(familyCtrl.typedMembers.any((m) => m.id == priyaUser.id), isFalse);

      final reqAfter = familyCtrl.incomingRequests.firstWhere((r) => r.id == 'req-incoming-102');
      expect(reqAfter.status, ConnectionRequestStatus.rejected);
    });
  });

  group('Family Care Connection — Medical Access Strict Separation', () {
    test('establishing mutual connection grants ZERO CareAccessGrants and no medical record access', () async {
      final familyCtrl = FamilyController();
      final profileCtrl = ProfileController.instance;

      // Check caregiver grant before connection
      expect(profileCtrl.caregiverGrant, isNull);

      // Connect with Ramesh
      final incoming = FamilyConnectionRequest(
        id: 'req-grant-isolation-001',
        senderId: rameshUser.id,
        senderName: rameshUser.name,
        senderNurovedId: rameshUser.nurovedId,
        recipientId: primaryUser.id,
        recipientName: primaryUser.name,
        recipientNurovedId: primaryUser.nurovedId,
        relation: 'Father',
        status: ConnectionRequestStatus.pending,
        createdAt: DateTime.now(),
      );
      fakeRepo.addConnectionRequestForTest(incoming);
      await familyCtrl.loadConnectionRequests();

      await familyCtrl.acceptConnectionRequest(
        'req-grant-isolation-001',
        reciprocalRelation: 'Child',
      );

      // Ramesh is now a connected family member
      expect(familyCtrl.typedMembers.any((m) => m.id == rameshUser.id), isTrue);

      // CareAccessGrant MUST STILL BE NULL
      expect(profileCtrl.caregiverGrant, isNull);

      // Active caregiver grant lookup from repo must return null
      final grantResult = await fakeRepo.getCaregiverGrant();
      expect(grantResult.dataOrNull, isNull);
    });
  });

  group('Family Care Connection — UI & Widget Flow Tests', () {
    testWidgets('renders all 3 tabs and switches views correctly', (tester) async {
      await tester.pumpWidget(
        createLocalizedTestWidget(child: const FamilyProfilesScreen()),
      );
      await tester.pumpAndSettle();

      // Check Header & Tab Bar
      expect(find.text('Family Care Connection'), findsOneWidget);
      expect(find.text('Connections'), findsOneWidget);
      expect(find.text('Requests'), findsOneWidget);
      expect(find.text('Connect'), findsOneWidget);

      // Initial tab is Connections: Primary Account Card is visible
      expect(find.text('John Patient'), findsOneWidget);
      expect(find.text('Primary Account (Self)'), findsOneWidget);
      expect(find.text('ACTIVE'), findsOneWidget);

      // Switch to Requests Tab
      await tester.tap(find.text('Requests'));
      await tester.pumpAndSettle();
      expect(find.text('Incoming Requests'), findsOneWidget);
      expect(find.text('Sent Requests'), findsOneWidget);
      expect(find.text('No incoming connection requests'), findsOneWidget);

      // Switch to Connect Hub Tab
      await tester.tap(find.text('Connect'));
      await tester.pumpAndSettle();
      expect(find.text('NuroVed ID'), findsWidgets);
      expect(find.text('QR Code'), findsOneWidget);
      expect(find.text('Find Account'), findsOneWidget);
    });

    testWidgets('Find by User ID displays account preview and opens request sheet', (tester) async {
      await tester.pumpWidget(
        createLocalizedTestWidget(
          child: const FamilyProfilesScreen(initialTabIndex: 2),
        ),
      );
      await tester.pumpAndSettle();

      // Enter Ramesh's NuroVed ID
      await tester.enterText(find.byType(TextField), rameshUser.nurovedId);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Find Account'));
      await tester.pumpAndSettle();

      // SendConnectionRequestSheet opens with user details
      expect(find.text('Account Found'), findsOneWidget);
      expect(find.text('Ramesh Patel'), findsWidgets);
      expect(find.text('Send Connection Request'), findsOneWidget);
    });

    testWidgets('QR Code view displays personal QR card with safety notice', (tester) async {
      await tester.pumpWidget(
        createLocalizedTestWidget(
          child: const FamilyProfilesScreen(initialTabIndex: 2),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to QR subtab
      await tester.tap(find.text('QR Code'));
      await tester.pumpAndSettle();

      expect(find.text('My Family Care QR'), findsWidgets);
      expect(find.byType(FamilyCareQrCard), findsOneWidget);
      expect(find.textContaining('Medical Access Separation: Family connection does not grant access'), findsOneWidget);
    });

    testWidgets('QR Scanner extracts ID safely and resolves user', (tester) async {
      UserPublicProfile? resolved;

      await tester.pumpWidget(
        createLocalizedTestWidget(
          child: Scaffold(
            body: FamilyCareQrScannerView(
              onUserResolved: (u) => resolved = u,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final state = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );

      // Simulate scanning deep link QR
      await state.handleScannedCode('nuroved://care/connect?v=1&uid=${rameshUser.nurovedId}');
      await tester.pumpAndSettle();

      expect(resolved, isNotNull);
      expect(resolved?.displayName, 'Ramesh Patel');
      expect(resolved?.nurovedId, rameshUser.nurovedId);
    });

    testWidgets('Incoming request card triggers ReciprocalConsentSheet on Accept', (tester) async {
      final familyCtrl = FamilyController();
      fakeRepo.addConnectionRequestForTest(
        FamilyConnectionRequest(
          id: 'req-ui-101',
          senderId: rameshUser.id,
          senderName: rameshUser.name,
          senderNurovedId: rameshUser.nurovedId,
          recipientId: primaryUser.id,
          recipientName: primaryUser.name,
          recipientNurovedId: primaryUser.nurovedId,
          relation: 'Father',
          status: ConnectionRequestStatus.pending,
          createdAt: DateTime.now(),
        ),
      );
      await familyCtrl.loadConnectionRequests();

      await tester.pumpWidget(
        createLocalizedTestWidget(
          child: const FamilyProfilesScreen(initialTabIndex: 1),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Ramesh Patel'), findsOneWidget);
      expect(find.text('Accept'), findsOneWidget);
      expect(find.text('Decline'), findsOneWidget);

      await tester.tap(find.text('Accept'));
      await tester.pumpAndSettle();

      // Reciprocal Consent Sheet opens
      expect(find.text('Confirm Mutual Connection'), findsOneWidget);
      expect(find.text('Confirm & Connect'), findsOneWidget);
      expect(find.byType(ReciprocalConsentSheet), findsOneWidget);

      // Tap Confirm & Connect
      await tester.tap(find.text('Confirm & Connect'));
      await tester.pumpAndSettle();

      // Bottom sheet closes and connection is established
      expect(find.byType(ReciprocalConsentSheet), findsNothing);
      expect(familyCtrl.typedMembers.any((m) => m.id == rameshUser.id), isTrue);
    });

    testWidgets('FindByUserIdView — Rejects non-hex and malformed ID client-side without lookup', (tester) async {
      await tester.pumpWidget(
        createLocalizedTestWidget(
          child: const Scaffold(body: SingleChildScrollView(child: FindByUserIdView())),
        ),
      );
      await tester.pumpAndSettle();

      final input = find.byType(TextField);
      expect(input, findsOneWidget);

      // Enter invalid non-hex ID
      await tester.enterText(input, 'NV-ZZZZ-9999');
      await tester.tap(find.text('Find Account'));
      await tester.pumpAndSettle();

      // Error message is displayed
      expect(find.text('Please enter a valid NuroVed ID (e.g. NV-XXXX-XXXX)'), findsOneWidget);
      expect(find.byType(SendConnectionRequestSheet), findsNothing);

      // Enter partial ID
      await tester.enterText(input, 'NV-8821');
      await tester.tap(find.text('Find Account'));
      await tester.pumpAndSettle();
      expect(find.text('Please enter a valid NuroVed ID (e.g. NV-XXXX-XXXX)'), findsOneWidget);
      expect(find.byType(SendConnectionRequestSheet), findsNothing);
    });

    testWidgets('FindByUserIdView — Canonical valid ID finds user and displays SendConnectionRequestSheet', (tester) async {
      await tester.pumpWidget(
        createLocalizedTestWidget(
          child: const Scaffold(body: SingleChildScrollView(child: FindByUserIdView())),
        ),
      );
      await tester.pumpAndSettle();

      final input = find.byType(TextField);
      await tester.enterText(input, '  nv-8821-4402  ');
      await tester.tap(find.text('Find Account'));
      await tester.pumpAndSettle();

      // Should open SendConnectionRequestSheet with Ramesh Patel
      expect(find.byType(SendConnectionRequestSheet), findsOneWidget);
      expect(find.text('Ramesh Patel'), findsOneWidget);
    });

    testWidgets('FindByUserIdView — Enforces double-submission and cooldown guard', (tester) async {
      var currentTime = DateTime(2026, 11, 7, 10, 0, 0);

      await tester.pumpWidget(
        createLocalizedTestWidget(
          child: Scaffold(
            body: SingleChildScrollView(
              child: FindByUserIdView(nowProvider: () => currentTime),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final input = find.byType(TextField);
      await tester.enterText(input, 'NV-8821-4402');

      // First lookup at t = 0
      await tester.tap(find.text('Find Account'));
      await tester.pumpAndSettle();
      expect(find.byType(SendConnectionRequestSheet), findsOneWidget);

      // Close bottom sheet
      Navigator.of(tester.element(find.byType(SendConnectionRequestSheet))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(SendConnectionRequestSheet), findsNothing);

      // Advance time by only 500ms (within 1.5s cooldown)
      currentTime = currentTime.add(const Duration(milliseconds: 500));

      // Immediate second lookup is blocked by cooldown
      await tester.tap(find.text('Find Account'));
      await tester.pumpAndSettle();
      expect(find.byType(SendConnectionRequestSheet), findsNothing);

      // Advance time past cooldown (total 2000ms > 1500ms)
      currentTime = currentTime.add(const Duration(milliseconds: 1500));

      // Third lookup succeeds after cooldown
      await tester.tap(find.text('Find Account'));
      await tester.pumpAndSettle();
      expect(find.byType(SendConnectionRequestSheet), findsOneWidget);
    });

    testWidgets('Responsive check: 320px width renders with zero RenderFlex overflow', (tester) async {
      await tester.pumpWidget(
        createLocalizedTestWidget(
          surfaceSize: const Size(320, 640),
          child: const FamilyProfilesScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('Accessibility check: 2.0x text scaling renders without crash', (tester) async {
      await tester.pumpWidget(
        createLocalizedTestWidget(
          textScaleFactor: 2.0,
          child: const FamilyProfilesScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('Multi-locale check: renders cleanly in Gujarati and Hindi', (tester) async {
      // Gujarati
      await tester.pumpWidget(
        createLocalizedTestWidget(
          locale: const Locale('gu'),
          child: const FamilyProfilesScreen(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('ફેમિલી કેર કનેક્શન'), findsOneWidget);
      expect(find.text('કનેક્શન્સ'), findsOneWidget);

      // Hindi
      await tester.pumpWidget(
        createLocalizedTestWidget(
          locale: const Locale('hi'),
          child: const FamilyProfilesScreen(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('फैमिली केयर कनेक्शन'), findsOneWidget);
      expect(find.text('कनेक्शन'), findsOneWidget);
    });
  });
}
