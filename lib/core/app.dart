import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'localization/app_locale_controller.dart';
import 'localization/app_localizations.dart';
import '../providers/auth_scope.dart';
import '../routes/app_routes.dart';
import '../screens/auth/splash_screen.dart';
import '../services/auth_service.dart';
import 'theme/app_theme.dart';

class BaghbaniApp extends StatefulWidget {
  const BaghbaniApp({super.key, required this.auth});
  final AuthController auth;

  @override
  State<BaghbaniApp> createState() => _BaghbaniAppState();
}

class _BaghbaniAppState extends State<BaghbaniApp> {
  late final AppLocaleController _localeController;

  @override
  void initState() {
    super.initState();
    _localeController = AppLocaleController()..addListener(_onLocaleChanged);
    _localeController.restore();
  }

  void _onLocaleChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _localeController.removeListener(_onLocaleChanged);
    _localeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppLocaleScope(
        controller: _localeController,
        child: AuthScope(
          controller: widget.auth,
          child: MaterialApp(
            title: 'Baghbani',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light,
            locale: _localeController.locale,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: const [Locale('en'), Locale('ur')],
            localeResolutionCallback: (locale, supportedLocales) {
              if (locale == null) return supportedLocales.first;
              for (final supportedLocale in supportedLocales) {
                if (supportedLocale.languageCode == locale.languageCode) {
                  return supportedLocale;
                }
              }
              return supportedLocales.first;
            },
            onGenerateRoute: AppRoutes.onGenerateRoute,
            home: const SplashScreen(),
          ),
        ),
      );
}
