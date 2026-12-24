import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'app_controller.dart';
import 'core/language.dart';
import 'ui/home_page.dart';
import 'ui/incoming.dart';
import 'ui/theme.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Gezinme çubuğunun arkası da arayüzün olsun; Android 14 ve öncesi bunu
  // istemeden yapmaz.
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  _followSystemLanguage();
  final app = await AppController.create();
  runApp(LftApp(app: app));
  await app.start(arguments);
}

void _followSystemLanguage() => isTurkish = prefersTurkish([
  for (final locale in WidgetsBinding.instance.platformDispatcher.locales)
    locale.languageCode,
]);

class LftApp extends StatefulWidget {
  const LftApp({super.key, required this.app});

  final AppController app;

  @override
  State<LftApp> createState() => _LftAppState();
}

class _LftAppState extends State<LftApp> with WidgetsBindingObserver {
  late final AppLifecycleListener _lifecycle;
  final _navigator = GlobalKey<NavigatorState>();

  AppController get _app => widget.app;

  @override
  void initState() {
    super.initState();
    // Geri tuşu gözleyicilere sırayla sorulur; bizimki MaterialApp'inkinden
    // önce kaydolur.
    WidgetsBinding.instance.addObserver(this);
    _onState(WidgetsBinding.instance.lifecycleState);
    _lifecycle = AppLifecycleListener(
      onStateChange: _onState,
      onResume: () {
        unawaited(_app.resumed());
        // Android ekranı yeniden kurduysa geri tuşunu kimin yöneteceğini
        // unutmuştur.
        SystemNavigator.setFrameworkHandlesBack(
          _navigator.currentState?.canPop() ?? false,
        );
      },
      onExitRequested: () async {
        await _app.node.stop();
        return AppExitResponse.exit;
      },
    );
  }

  void _onState(AppLifecycleState? state) => _app.foreground =
      state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;

  @override
  void didChangeLocales(List<Locale>? locales) {
    setState(_followSystemLanguage);
    _app.languageChanged();
  }

  /// Yanıt bekleyen bir pencere varken geri tuşu arkadaki sayfayı kapatmasın.
  @override
  Future<bool> didPopRoute() async => IncomingLayer.isOpen(_app);

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'LFT',
    debugShowCheckedModeBanner: false,
    navigatorKey: _navigator,
    locale: Locale(isTurkish ? 'tr' : 'en'),
    supportedLocales: const [Locale('en'), Locale('tr')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: lftTheme(Brightness.light),
    darkTheme: lftTheme(Brightness.dark),
    builder: (context, page) => AnnotatedRegion<SystemUiOverlayStyle>(
      value: systemBars(Theme.of(context).brightness),
      child: IncomingLayer(app: _app, child: page!),
    ),
    home: HomePage(app: _app),
  );
}
