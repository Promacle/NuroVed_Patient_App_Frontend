import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nuroved_patient/features/diet/screens/food_scanner_screen.dart';
import 'package:nuroved_patient/features/home/screens/home_screen.dart';
import 'package:nuroved_patient/features/profile/screens/profile_screen.dart';
import 'package:nuroved_patient/features/records/screens/records_screen.dart';
import 'package:nuroved_patient/features/visits/screens/visits_screen.dart';

import '../../../app/app_router.dart';
import '../controllers/home_controller.dart';
import '../widgets/custom_bottom_nav.dart';

class MainLayout extends StatefulWidget {
  final int initialIndex;

  const MainLayout({super.key, this.initialIndex = 0});

  @override
  State<MainLayout> createState() => _MainLayoutState();
}

class _MainLayoutState extends State<MainLayout> {
  final HomeController _homeController = HomeController();

  final List<GlobalKey<NavigatorState>> _navigatorKeys = [
    GlobalKey<NavigatorState>(), // Home
    GlobalKey<NavigatorState>(), // Records
    GlobalKey<NavigatorState>(), // Food Scanner
    GlobalKey<NavigatorState>(), // Visits
    GlobalKey<NavigatorState>(), // Profile
  ];

  @override
  void initState() {
    super.initState();
    _homeController.setTab(widget.initialIndex);
  }

  Widget _buildTabNavigator(int index, Widget rootPage) {
    return Navigator(
      key: _navigatorKeys[index],
      onGenerateRoute: (settings) {
        // If it's the root of the tab, show the main feature page
        if (settings.name == '/' || settings.name == null) {
          return MaterialPageRoute(
            builder: (_) => index == 2
                ? ListenableBuilder(
                    listenable: _homeController,
                    builder: (context, _) {
                      return _homeController.currentIndex == 2
                          ? const FoodScannerScreen()
                          : const SizedBox.shrink();
                    },
                  )
                : rootPage,
          );
        }
        // Otherwise, use our central AppRouter for sub-pages
        return AppRouter.generateRoute(settings);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _homeController,
      builder: (context, _) {
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, result) async {
            if (didPop) return;

            final currentNavigator =
                _navigatorKeys[_homeController.currentIndex].currentState;

            // Nested navigation back button logic
            if (currentNavigator != null && currentNavigator.canPop()) {
              currentNavigator.pop();
            } else if (_homeController.currentIndex != 0) {
              _homeController.setTab(0);
            } else {
              if (context.mounted) {
                final rootNav = Navigator.of(context);
                if (rootNav.canPop()) {
                  rootNav.pop();
                } else {
                  SystemNavigator.pop();
                }
              }
            }
          },
          child: Scaffold(
            // Enables the background content to show behind the floating bar
            extendBody: true,
            body: IndexedStack(
              index: _homeController.currentIndex,
              children: [
                _buildTabNavigator(0, const HomeScreen()),
                _buildTabNavigator(1, const RecordsScreen()),
                _buildTabNavigator(2, const FoodScannerScreen()),
                _buildTabNavigator(3, const VisitsScreen()),
                _buildTabNavigator(4, const ProfileScreen()),
              ],
            ),
            // Floating navigation bar with blur effect and safe area insets
            bottomNavigationBar: SafeArea(
              top: false,
              bottom: true,
              minimum: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: CustomBottomNav(
                  currentIndex: _homeController.currentIndex,
                  onTap: (index) {
                    if (index == _homeController.currentIndex) {
                      // Smart Reset: Tapping active icon returns to root
                      _navigatorKeys[index].currentState?.popUntil(
                        (route) => route.isFirst,
                      );
                    } else {
                      _homeController.setTab(index);
                    }
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
