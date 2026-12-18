import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:nuroved_patient/core/models/family_member.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/models/user_public_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_profile_repository.dart';
import 'package:nuroved_patient/features/family/widgets/family_care_qr_scanner_view.dart';
import 'package:nuroved_patient/features/family/widgets/reciprocal_consent_sheet.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget buildScannerTestWidget({required Widget child}) {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: const [Locale('en')],
    home: Scaffold(body: child),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeProfileRepository fakeRepo;
  late UserProfile primaryUser;
  late UserProfile connectedUser;
  late UserProfile otherUser;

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
      allergies: [],
      chronicConditions: [],
    );

    connectedUser = const UserProfile(
      id: '22220002-0000-4000-8000-000000000002',
      name: 'Alice Patient',
      email: 'alice@example.com',
      phone: '+919876543211',
      dateOfBirth: '12/12/1988',
      gender: 'Female',
      height: '165',
      weight: '60',
      bloodGroup: 'A+',
      allergies: [],
      chronicConditions: [],
    );

    otherUser = const UserProfile(
      id: '33330003-0000-4000-8000-000000000003',
      name: 'Dr. Ramesh Patel',
      email: 'ramesh@example.com',
      phone: '+919876543212',
      dateOfBirth: '15/05/1975',
      gender: 'Male',
      height: '175',
      weight: '72',
      bloodGroup: 'O+',
      allergies: [],
      chronicConditions: [],
    );

    fakeRepo = FakeProfileRepository(
      initialProfile: primaryUser,
      initialFamily: [
        FamilyMember(
          id: connectedUser.id,
          name: connectedUser.name,
          relation: 'Sister',
          memberUserId: connectedUser.id,
          nurovedId: connectedUser.nurovedId,
        ),
      ],
      initialRegisteredUsers: [connectedUser, otherUser],
    );

    ProfileController.resetForTesting(
      repository: fakeRepo,
      initialProfile: primaryUser,
      initialFamily: [
        FamilyMember(
          id: connectedUser.id,
          name: connectedUser.name,
          relation: 'Sister',
          memberUserId: connectedUser.id,
          nurovedId: connectedUser.nurovedId,
        ),
      ],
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

  group('FamilyCareQrScannerView — Lifecycle & Error Suppression', () {
    testWidgets('Scanner controller is configured with autoStart: true and QR-only format', (tester) async {
      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      final state = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );

      expect(state.scannerController.autoStart, isTrue);
      expect(state.scannerController.formats, [BarcodeFormat.qrCode]);
    });

    testWidgets('Scanner UI has ZERO written instructions or text overlays inside camera preview', (tester) async {
      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      // Ensure absolutely no instruction text is rendered
      expect(find.textContaining('Align the family care QR code'), findsNothing);
      expect(find.textContaining('instruction'), findsNothing);
      expect(find.textContaining('Align'), findsNothing);

      // Icon-only controls are present
      expect(find.byIcon(Icons.close_rounded), findsOneWidget);
      expect(find.byIcon(Icons.flash_off_rounded), findsOneWidget);
      expect(find.byIcon(Icons.cameraswitch_outlined), findsOneWidget);
    });

    testWidgets('Tapping Close icon invokes onClose callback', (tester) async {
      bool closed = false;
      await tester.pumpWidget(
        buildScannerTestWidget(
          child: FamilyCareQrScannerView(onClose: () => closed = true),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();

      expect(closed, isTrue);
    });

    testWidgets('Parent rebuild preserves the same scanner controller instance', (tester) async {
      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      final state1 = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );
      final initialController = state1.scannerController;

      // Force parent rebuild
      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      final state2 = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );
      expect(state2.scannerController, same(initialController));
    });

    testWidgets('App lifecycle changes (paused and resumed) are handled without error', (tester) async {
      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      final state = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );

      // Transition to paused
      state.didChangeAppLifecycleState(AppLifecycleState.paused);
      await tester.pump();

      // Transition to resumed
      state.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.byType(FamilyCareQrScannerView), findsOneWidget);
    });

    testWidgets('Closing scanner and reopening mounts new clean controller', (tester) async {
      // 1. Mount scanner
      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();
      expect(find.byType(FamilyCareQrScannerView), findsOneWidget);

      // 2. Unmount scanner (e.g. switch to other tab)
      await tester.pumpWidget(
        buildScannerTestWidget(child: const SizedBox(key: ValueKey('empty'))),
      );
      await tester.pumpAndSettle();
      expect(find.byType(FamilyCareQrScannerView), findsNothing);

      // 3. Re-mount scanner
      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();
      expect(find.byType(FamilyCareQrScannerView), findsOneWidget);
    });

    testWidgets('Self-scanning is blocked with clear feedback', (tester) async {
      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      final state = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );

      // Simulate scanning own QR code
      final ownPayload = 'nuroved://care/connect?v=1&uid=${primaryUser.nurovedId}';
      await state.handleScannedCode(ownPayload);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('You cannot connect with your own account.'), findsOneWidget);
      expect(find.byType(SendConnectionRequestSheet), findsNothing);
    });

    testWidgets('Scanning already connected member displays informative message', (tester) async {
      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      final state = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );

      // Simulate scanning connected member QR code
      final payload = 'nuroved://care/connect?v=1&uid=${connectedUser.nurovedId}';
      await state.handleScannedCode(payload);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('You are already connected with this family member.'), findsOneWidget);
      expect(find.byType(SendConnectionRequestSheet), findsNothing);
    });

    testWidgets('Scanning eligible user resolves account with onUserResolved callback', (tester) async {
      UserPublicProfile? resolved;
      await tester.pumpWidget(
        buildScannerTestWidget(
          child: FamilyCareQrScannerView(
            onUserResolved: (u) => resolved = u,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final state = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );

      final payload = 'nuroved://care/connect?v=1&uid=${otherUser.nurovedId}';
      await state.handleScannedCode(payload);
      await tester.pumpAndSettle();

      expect(resolved, isNotNull);
      expect(resolved?.displayName, 'Dr. Ramesh Patel');
      expect(resolved?.nurovedId, otherUser.nurovedId);
    });

    testWidgets('Without callback, opens SendConnectionRequestSheet and closes cleanly', (tester) async {
      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      final state = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );

      final payload = 'nuroved://care/connect?v=1&uid=${otherUser.nurovedId}';
      // Trigger detection
      state.handleScannedCode(payload);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(SendConnectionRequestSheet), findsOneWidget);
      expect(find.text('Dr. Ramesh Patel'), findsOneWidget);

      // Dismiss modal
      Navigator.pop(tester.element(find.byType(SendConnectionRequestSheet)));
      await tester.pumpAndSettle();
      expect(find.byType(SendConnectionRequestSheet), findsNothing);
    });

    testWidgets('Repeated detections are blocked while processing or modal is active', (tester) async {
      int resolveCount = 0;
      await tester.pumpWidget(
        buildScannerTestWidget(
          child: FamilyCareQrScannerView(
            onUserResolved: (u) => resolveCount++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final state = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );

      final payload = 'nuroved://care/connect?v=1&uid=${otherUser.nurovedId}';

      // Fire two detections concurrently before event loop ticks
      state.handleScannedCode(payload);
      state.handleScannedCode(payload);
      await tester.pumpAndSettle();

      // Only one lookup & resolution occurred
      expect(resolveCount, 1);
    });

    testWidgets('Camera permission denied displays dedicated clean fallback UI outside camera', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
        (MethodCall methodCall) async {
          switch (methodCall.method) {
            case 'state':
              return 2; // denied
            case 'request':
              return false; // denied
            default:
              return null;
          }
        },
      );

      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FamilyCareQrScannerView), findsOneWidget);
      expect(find.text('Camera Permission Required'), findsOneWidget);
      expect(find.text('Grant Permission'), findsOneWidget);
      expect(find.byIcon(Icons.no_photography_outlined), findsOneWidget);
    });

    testWidgets('Scanner state transitions to cameraReady and mounts MobileScanner when authorized', (tester) async {
      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      final state = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );

      expect(state.scannerState, FamilyScannerState.cameraReady);
      expect(find.byType(MobileScanner), findsOneWidget);
    });

    testWidgets('Scanner state transitions to permissionDenied when undetermined and denied, MobileScanner NOT mounted', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
        (MethodCall methodCall) async {
          switch (methodCall.method) {
            case 'state':
              return 0; // undetermined
            case 'request':
              return false; // denied
            default:
              return null;
          }
        },
      );

      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      final state = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );

      expect(state.scannerState, FamilyScannerState.permissionDenied);
      // MobileScanner must NOT be mounted when permission is denied
      expect(find.byType(MobileScanner), findsNothing);
      expect(find.text('Camera Permission Required'), findsOneWidget);
    });

    testWidgets('Scanner state transitions to cameraReady when undetermined and granted', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
        (MethodCall methodCall) async {
          switch (methodCall.method) {
            case 'state':
              return 0; // undetermined
            case 'request':
              return true; // granted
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
            default:
              return null;
          }
        },
      );

      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      final state = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );

      expect(state.scannerState, FamilyScannerState.cameraReady);
      expect(find.byType(MobileScanner), findsOneWidget);
    });

    testWidgets('Resuming from Settings transitions from permanentlyDenied to cameraReady when authorized', (tester) async {
      int mockState = 2; // initially permanently denied
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
        (MethodCall methodCall) async {
          switch (methodCall.method) {
            case 'state':
              return mockState;
            case 'request':
              return false;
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
            default:
              return null;
          }
        },
      );

      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      final state = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );
      expect(
        state.scannerState,
        anyOf(FamilyScannerState.permanentlyDenied, FamilyScannerState.permissionDenied),
      );
      expect(find.byType(MobileScanner), findsNothing);

      // Simulate user opening settings and granting camera access
      mockState = 1; // authorized now
      state.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(state.scannerState, FamilyScannerState.cameraReady);
      expect(find.byType(MobileScanner), findsOneWidget);
    });

    testWidgets('Session conflict (controllerAlreadyInitialized) renders Camera Session Busy and retry recovers', (tester) async {
      int startCount = 0;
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
              startCount++;
              if (startCount <= 2) {
                // Return ALREADY_STARTED error for initial mount + auto-recovery
                throw PlatformException(
                  code: 'MOBILE_SCANNER_ALREADY_STARTED_ERROR',
                  message: 'The scanner was already started.',
                );
              }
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
              return null;
            default:
              return null;
          }
        },
      );

      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      final state = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );

      expect(state.scannerState, FamilyScannerState.cameraBusy);
      expect(find.text('Camera Session Busy'), findsOneWidget);
      expect(find.text('Retry Camera'), findsOneWidget);

      // Tap Retry Camera to take control and successfully initialize
      await tester.tap(find.text('Retry Camera'));
      await tester.pumpAndSettle();

      expect(state.scannerState, FamilyScannerState.cameraReady);
      expect(find.text('Camera Session Busy'), findsNothing);
    });

    testWidgets('Unsupported camera error sets cameraUnavailable state and renders fallback', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
        (MethodCall methodCall) async {
          switch (methodCall.method) {
            case 'state':
              return 1;
            case 'request':
              return true;
            case 'start':
              throw PlatformException(
                code: 'MOBILE_SCANNER_NO_CAMERA_ERROR',
                message: 'No camera available.',
              );
            case 'stop':
              return null;
            default:
              return null;
          }
        },
      );

      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      final state = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );

      expect(state.scannerState, FamilyScannerState.cameraUnavailable);
      expect(find.text('Camera preview is unavailable on this device.'), findsOneWidget);
      expect(find.text('Retry Camera'), findsOneWidget);
    });

    testWidgets('Generic camera error sets initializationFailed state and renders fallback', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
        (MethodCall methodCall) async {
          switch (methodCall.method) {
            case 'state':
              return 1;
            case 'request':
              return true;
            case 'start':
              throw PlatformException(
                code: 'UNKNOWN_PLATFORM_ERROR',
                message: 'Unknown camera failure.',
              );
            case 'stop':
              return null;
            default:
              return null;
          }
        },
      );

      await tester.pumpWidget(
        buildScannerTestWidget(child: const FamilyCareQrScannerView()),
      );
      await tester.pumpAndSettle();

      final state = tester.state<FamilyCareQrScannerViewState>(
        find.byType(FamilyCareQrScannerView),
      );

      expect(state.scannerState, FamilyScannerState.initializationFailed);
      expect(find.text('Camera Initialization Failed'), findsOneWidget);
      expect(find.text('Retry Camera'), findsOneWidget);
    });
  });
}
