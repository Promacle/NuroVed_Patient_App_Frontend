import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/app/app_router.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/repositories/fake/fake_auth_repository.dart';
import 'package:nuroved_patient/features/auth/controllers/auth_controller.dart';
import 'package:nuroved_patient/features/home/controllers/home_controller.dart';
import 'package:nuroved_patient/features/home/screens/main_layout.dart';
import 'package:nuroved_patient/features/premium/controllers/subscription_controller.dart';
import 'package:nuroved_patient/features/premium/screens/premium_screen.dart';
import 'package:nuroved_patient/features/premium/screens/purchase_screen.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeAuthRepository fakeAuth;
  late AuthController authController;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    fakeAuth = FakeAuthRepository(
      initialUser: UserProfile.empty(),
    );
    AppRouter.authRepository = fakeAuth;
    authController = AuthController(authRepository: fakeAuth);
    HomeController().setTab(0);
    SubscriptionController.resetForTesting();
  });

  tearDown(() {
    authController.dispose();
    fakeAuth.dispose();
  });

  Widget buildLocalizedWidget({
    required Widget child,
    Locale locale = const Locale('en'),
    RouteFactory? onGenerateRoute,
    MediaQueryData? mediaQueryData,
  }) {
    Widget app = MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthController>.value(value: authController),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [
          Locale('en'),
          Locale('gu'),
          Locale('hi'),
        ],
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        onGenerateRoute: onGenerateRoute,
        home: child,
      ),
    );

    if (mediaQueryData != null) {
      app = MediaQuery(
        data: mediaQueryData,
        child: app,
      );
    }

    return app;
  }

  group('Task 4: Explore Premium UI/UX Redesign & Subscription Experience', () {
    testWidgets('1. Free/Preview user flow renders hero card and continue button',
        (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(child: const PremiumScreen()),
      );
      await tester.pumpAndSettle();

      // Header
      expect(find.text('Explore Premium'), findsOneWidget);
      expect(find.text('Unlock The Full Potential Of Your Health'), findsOneWidget);

      // Hero Card
      expect(find.text('PREMIUM'), findsOneWidget);
      expect(find.text('Upgrade to premium'), findsOneWidget);
      expect(
        find.text('Unlock the full power of NuroVed and take control of your health.'),
        findsOneWidget,
      );

      // Plans
      expect(find.text('Yearly Premium'), findsOneWidget);
      expect(find.text('Monthly Premium'), findsOneWidget);

      // Sticky Continue Button
      expect(find.byKey(const ValueKey('continue_to_premium_button')), findsOneWidget);
      expect(find.text('Continue to Premium'), findsOneWidget);
    });

    testWidgets('2. Active Premium subscriber renders active membership card',
        (tester) async {
      SubscriptionController.resetForTesting(
        tier: SubscriptionTier.premium,
        planName: 'Yearly Premium',
        renewalDate: DateTime(2027, 5, 15),
      );

      await tester.pumpWidget(
        buildLocalizedWidget(child: const PremiumScreen()),
      );
      await tester.pumpAndSettle();

      // Active Membership Badge
      expect(find.text('Active Premium Member'), findsOneWidget);
      expect(find.text('Your subscription is currently active (Yearly Premium).'), findsOneWidget);
      expect(find.text('Renews on 15 May 2027'), findsOneWidget);
      expect(find.text('Manage Subscription'), findsOneWidget);

      // Continue to Premium should NOT be shown for active subscribers
      expect(find.byKey(const ValueKey('continue_to_premium_button')), findsNothing);

      // Tap Manage Subscription opens dialog
      await tester.tap(find.text('Manage Subscription'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('3. Plan selection toggles between Monthly and Yearly',
        (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(child: const PremiumScreen()),
      );
      await tester.pumpAndSettle();

      // Yearly is default selected
      expect(find.text('Most Popular'), findsOneWidget);
      expect(find.text('₹67'), findsOneWidget);
      expect(find.text('₹89'), findsOneWidget);

      // Tap Monthly Card
      final plan0 = find.byKey(const ValueKey('plan_card_0'));
      await tester.ensureVisible(plan0);
      await tester.tap(plan0);
      await tester.pumpAndSettle();

      // Tap Yearly Card
      final plan1 = find.byKey(const ValueKey('plan_card_1'));
      await tester.ensureVisible(plan1);
      await tester.tap(plan1);
      await tester.pumpAndSettle();
    });

    testWidgets('4. Continue button passes selected plan args to purchase screen',
        (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(
          onGenerateRoute: AppRouter.generateRoute,
          child: const PremiumScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Yearly is selected by default -> scroll to Continue and tap
      final continueBtn = find.byKey(const ValueKey('continue_to_premium_button'));
      await tester.scrollUntilVisible(continueBtn, 100);
      await tester.tap(continueBtn);
      await tester.pumpAndSettle();

      // Verify navigated to PurchaseScreen with Yearly Premium arguments
      expect(find.byType(PurchaseScreen), findsOneWidget);
      expect(find.text('In-App Purchases Unavailable in MVP'), findsOneWidget);
      expect(find.text('Return to App'), findsOneWidget);
    });

    testWidgets('5. Preview mode disclosure notice is clearly displayed',
        (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(child: const PremiumScreen()),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Subscriptions are currently in preview mode. In-app checkout is disabled until store release.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('6. Feature benefits are grouped into clinical categories with badges',
        (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(child: const PremiumScreen()),
      );
      await tester.pumpAndSettle();

      // Categories
      expect(find.text('Clinical & Records'), findsOneWidget);
      expect(find.text('Intelligence & Nutrition'), findsOneWidget);
      expect(find.text('Connected Care & Family'), findsOneWidget);

      // Features
      expect(find.text('Unlimited Scanner'), findsOneWidget);
      expect(find.text('Advanced Timeline'), findsOneWidget);
      expect(find.text('AI Health Insights'), findsOneWidget);
      expect(find.text('Context Aware Diet Plans'), findsOneWidget);
      expect(find.text('Family Profiles'), findsOneWidget);
      expect(find.text('Share with Doctors'), findsOneWidget);

      // Badges
      expect(find.text('Included'), findsNWidgets(5));
      expect(find.text('Coming Soon'), findsOneWidget);
    });

    testWidgets('7. Expandable FAQ accordion expands and collapses properly',
        (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(child: const PremiumScreen()),
      );
      await tester.pumpAndSettle();

      expect(find.text('Frequently Asked Questions'), findsOneWidget);
      expect(find.text('What features are included in NuroVed Premium?'), findsOneWidget);

      final faq0 = find.byKey(const ValueKey('faq_tile_0'));
      await tester.ensureVisible(faq0);
      await tester.tap(faq0);
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Premium gives you access to Family Profiles, Unlimited Document Scanning, AI Health Insights, and Smart Diet Recommendations.',
        ),
        findsOneWidget,
      );

      // Collapse FAQ 0
      await tester.tap(faq0);
      await tester.pumpAndSettle();
    });

    testWidgets('8. Restore purchases shows feedback in preview mode',
        (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(child: const PremiumScreen()),
      );
      await tester.pumpAndSettle();

      final restoreBtn = find.byKey(const ValueKey('restore_purchases_button'));
      expect(restoreBtn, findsOneWidget);

      await tester.ensureVisible(restoreBtn);
      await tester.tap(restoreBtn);

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();

      expect(
        find.text('No active store subscription found for this account.'),
        findsOneWidget,
      );
    });

    testWidgets('9. Back navigation cleanly pops to origin',
        (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(
          child: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const PremiumScreen()),
                ),
                child: const Text('Open Premium'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Premium'));
      await tester.pumpAndSettle();

      expect(find.byType(PremiumScreen), findsOneWidget);

      // Tap back button
      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();

      expect(find.byType(PremiumScreen), findsNothing);
      expect(find.text('Open Premium'), findsOneWidget);
    });

    testWidgets('10. Bottom navigation safe-area defense inside MainLayout hierarchy',
        (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(
          onGenerateRoute: AppRouter.generateRoute,
          child: const MainLayout(
            initialIndex: 0,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Navigate to Premium
      final crownBtn = find.byTooltip('Upgrade to Premium');
      expect(crownBtn, findsOneWidget);
      await tester.tap(crownBtn);
      await tester.pumpAndSettle();

      expect(find.byType(PremiumScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('continue_to_premium_button')), findsOneWidget);
    });

    testWidgets('11. Renders without RenderFlex overflow on narrow 320px device',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        buildLocalizedWidget(child: const PremiumScreen()),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PremiumScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('12. Resilient under 2.0x text scaling without layout crash',
        (tester) async {
      tester.view.physicalSize = const Size(400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        buildLocalizedWidget(
          mediaQueryData: const MediaQueryData(
            textScaler: TextScaler.linear(2.0),
          ),
          child: const PremiumScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PremiumScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('13. Gujarati localization rendering across all sections',
        (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(
          locale: const Locale('gu'),
          child: const PremiumScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Gujarati strings
      expect(find.text('પ્રીમિયમ શોધો'), findsOneWidget);
      expect(find.text('વાર્ષિક પ્રીમિયમ'), findsOneWidget);
      expect(find.text('માસિક પ્રીમિયમ'), findsOneWidget);
      expect(find.text('પ્રીમિયમ પર આગળ વધો'), findsOneWidget);
      expect(find.text('સમાવિષ્ટ'), findsNWidgets(5));
      expect(find.text('ટૂંક સમયમાં'), findsOneWidget);
      expect(find.text('વારંવાર પૂછાતા પ્રશ્નો'), findsOneWidget);
    });

    testWidgets('14. Hindi localization rendering across all sections',
        (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(
          locale: const Locale('hi'),
          child: const PremiumScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Hindi strings
      expect(find.text('प्रीमियम एक्सप्लोर करें'), findsOneWidget);
      expect(find.text('वार्षिक प्रीमियम'), findsOneWidget);
      expect(find.text('मासिक प्रीमियम'), findsOneWidget);
      expect(find.text('प्रीमियम पर आगे बढ़ें'), findsOneWidget);
      expect(find.text('शामिल'), findsNWidgets(5));
      expect(find.text('जल्द आ रहा है'), findsOneWidget);
      expect(find.text('अक्सर पूछे जाने वाले प्रश्न'), findsOneWidget);
    });

    testWidgets('15. Task 4B: Continue button is in normal scrollable content and NOT in Positioned/overlay',
        (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(
          child: const PremiumScreen(),
        ),
      );
      await tester.pumpAndSettle();

      final ctaFinder = find.byKey(const ValueKey('continue_to_premium_button'));
      expect(ctaFinder, findsOneWidget);

      // Verify NOT inside any Positioned or overlay
      expect(
        find.ancestor(of: ctaFinder, matching: find.byType(Positioned)),
        findsNothing,
      );

      // Verify it is inside SingleChildScrollView
      expect(
        find.ancestor(of: ctaFinder, matching: find.byType(SingleChildScrollView)),
        findsOneWidget,
      );
    });

    testWidgets('16. Task 4B: Continue button appears directly after Select Your Plan section',
        (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(
          child: const PremiumScreen(),
        ),
      );
      await tester.pumpAndSettle();

      final ctaFinder = find.byKey(const ValueKey('continue_to_premium_button'));
      final planFinder = find.byKey(const ValueKey('plan_card_0'));
      final trustFinder = find.text('100% Private & Encrypted');

      // Scroll so the plan card and continue button are visible
      await tester.scrollUntilVisible(ctaFinder, 100);
      await tester.pumpAndSettle();

      final double planY = tester.getTopLeft(planFinder).dy;
      final double ctaY = tester.getTopLeft(ctaFinder).dy;

      // Plan card comes before the CTA button
      expect(planY, lessThan(ctaY));

      // Scroll a bit more so trust section is visible
      await tester.scrollUntilVisible(trustFinder, 100);
      await tester.pumpAndSettle();

      final double ctaYAfter = tester.getTopLeft(ctaFinder).dy;
      final double trustY = tester.getTopLeft(trustFinder).dy;

      // CTA button comes before the Trust & Privacy section
      expect(ctaYAfter, lessThan(trustY));
    });

    testWidgets('17. Task 4B: Continue button scrolls naturally when dragging the page',
        (tester) async {
      await tester.pumpWidget(
        buildLocalizedWidget(
          child: const PremiumScreen(),
        ),
      );
      await tester.pumpAndSettle();

      final ctaFinder = find.byKey(const ValueKey('continue_to_premium_button'));
      expect(ctaFinder, findsOneWidget);

      final double initialY = tester.getTopLeft(ctaFinder).dy;

      // Drag the scrollable up by 100px
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -100));
      await tester.pump();

      final double scrolledY = tester.getTopLeft(ctaFinder).dy;

      // The button moved up by 100px, proving natural scroll behavior (not fixed/sticky)
      expect(scrolledY, equals(initialY - 100));
    });
  });
}
