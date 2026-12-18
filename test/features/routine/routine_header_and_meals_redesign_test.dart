import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuroved_patient/core/localization/locale_controller.dart';
import 'package:nuroved_patient/core/models/family_member.dart';
import 'package:nuroved_patient/core/models/user_profile.dart';
import 'package:nuroved_patient/core/theme/app_colors.dart';
import 'package:nuroved_patient/features/profile/controllers/profile_controller.dart';
import 'package:nuroved_patient/features/routine/controllers/routine_controller.dart';
import 'package:nuroved_patient/features/routine/screens/routine_screen.dart';
import 'package:nuroved_patient/features/routine/widgets/routine_tile.dart';
import 'package:nuroved_patient/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences testPrefs;
  late LocaleController localeController;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    testPrefs = await SharedPreferences.getInstance();
    localeController = LocaleController.instance;
    await localeController.init(preferences: testPrefs);
    await localeController.setLanguageCode('en', preferences: testPrefs);

    ProfileController.resetForTesting(
      initialProfile: const UserProfile(
        id: 'subject-patient-001',
        name: 'Test Patient',
        email: 'patient@example.com',
        phone: '+919876543210',
        dateOfBirth: '1980-05-15',
        gender: 'Male',
        height: '175',
        weight: '70',
        bloodGroup: 'B+',
        allergies: ['Peanuts'],
        chronicConditions: ['Type 2 Diabetes'],
      ),
      initialFamily: [
        const FamilyMember(
          id: 'subject-family-001',
          name: 'Spouse Test',
          relation: 'Spouse',
        ),
      ],
    );
    RoutineController.resetForTesting();
  });

  Widget buildTestTile({
    required Widget child,
    Locale locale = const Locale('en'),
    double width = 360,
  }) {
    return MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Center(
          child: SizedBox(width: width, child: child),
        ),
      ),
    );
  }

  Widget buildRoutineScreenApp({Locale locale = const Locale('en')}) {
    return MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const RoutineScreen(),
    );
  }

  group('RoutineScreen Header Alignment & Layout', () {
    testWidgets('header sits at top without outer SafeArea padding gap', (
      tester,
    ) async {
      await tester.pumpWidget(buildRoutineScreenApp());
      await tester.pumpAndSettle();

      // Top container should have AppColors.kTopBg and 36 border radius
      final headerFinder = find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).color == AppColors.kTopBg,
      );
      expect(headerFinder, findsOneWidget);

      // Verify header components
      expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
      expect(find.text('Routine'), findsOneWidget);
      expect(find.text('Medication & health habit tracker'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('RoutineTile Redesign & Responsiveness', () {
    testWidgets(
      'renders completed meal card with category badge, meal name, chips, and Done badge',
      (tester) async {
        bool tapped = false;
        await tester.pumpWidget(
          buildTestTile(
            child: RoutineTile(
              title: 'Breakfast',
              subtitle: '08:00 AM',
              mealName: 'Oatmeal with Almond Milk',
              calories: '350 Calories',
              ingredients: const ['rolled oats', 'almond milk'],
              isCompleted: true,
              onTap: () {
                tapped = true;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('BREAKFAST'), findsOneWidget);
        expect(find.text('Oatmeal with Almond Milk'), findsOneWidget);
        expect(find.text('08:00 AM'), findsOneWidget);
        expect(find.text('350 Calories'), findsOneWidget);
        expect(find.text('2 items'), findsOneWidget);
        expect(find.text('Done'), findsOneWidget);
        expect(find.byIcon(Icons.wb_sunny_outlined), findsOneWidget);
        expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

        await tester.tap(find.byType(RoutineTile));
        expect(tapped, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'renders pending meal card with chevron and without Done badge',
      (tester) async {
        await tester.pumpWidget(
          buildTestTile(
            child: RoutineTile(
              title: 'Lunch',
              subtitle: '12:30 PM',
              mealName: 'Grilled Chicken Salad',
              calories: '450 Calories',
              isCompleted: false,
              onTap: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('LUNCH'), findsOneWidget);
        expect(find.text('Grilled Chicken Salad'), findsOneWidget);
        expect(find.text('12:30 PM'), findsOneWidget);
        expect(find.text('450 Calories'), findsOneWidget);
        expect(find.byIcon(Icons.lunch_dining_outlined), findsOneWidget);
        expect(find.byIcon(Icons.arrow_forward_ios_rounded), findsOneWidget);
        expect(find.text('Done'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('resilient on narrow 320px screen without overflow', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildTestTile(
          width: 320,
          child: RoutineTile(
            title: 'Evening Snack',
            subtitle: '04:30 PM',
            mealName: 'Mixed Organic Roasted Almonds and Greek Yogurt with Honey',
            calories: '280 Calories',
            ingredients: const ['almonds', 'greek yogurt', 'raw honey'],
            isCompleted: false,
            onTap: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('EVENING SNACK'), findsOneWidget);
      expect(
        find.text('Mixed Organic Roasted Almonds and Greek Yogurt with Honey'),
        findsOneWidget,
      );
      expect(find.text('04:30 PM'), findsOneWidget);
      expect(find.text('280 Calories'), findsOneWidget);
      expect(find.text('3 items'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders category icons correctly for different meal types', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildTestTile(
          child: Column(
            children: [
              RoutineTile(
                title: 'Breakfast',
                subtitle: '08:00 AM',
                onTap: () {},
              ),
              RoutineTile(
                title: 'Lunch',
                subtitle: '01:00 PM',
                onTap: () {},
              ),
              RoutineTile(
                title: 'Dinner',
                subtitle: '08:00 PM',
                onTap: () {},
              ),
              RoutineTile(
                title: 'Snack',
                subtitle: '05:00 PM',
                onTap: () {},
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.wb_sunny_outlined), findsOneWidget);
      expect(find.byIcon(Icons.lunch_dining_outlined), findsOneWidget);
      expect(find.byIcon(Icons.dinner_dining_outlined), findsOneWidget);
      expect(find.byIcon(Icons.apple_outlined), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('RoutineScreen Meals Tab Empty State', () {
    testWidgets('shows empty state when active subject has no meals', (
      tester,
    ) async {
      final controller = RoutineController();
      controller.setSubject('subject-family-001');

      await tester.pumpWidget(buildRoutineScreenApp());
      await tester.pumpAndSettle();

      expect(find.text('No reminders for today'), findsOneWidget);
      expect(find.text('Add your daily medicines or wellness routines.'), findsOneWidget);
      expect(find.byIcon(Icons.restaurant_outlined), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
