import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'state/ledger_controller.dart';
import 'ui/home_screen.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const KunnashBloodApp());
}

class KunnashBloodApp extends StatefulWidget {
  const KunnashBloodApp({super.key, this.controller});
  final LedgerController? controller;

  @override
  State<KunnashBloodApp> createState() => _KunnashBloodAppState();
}

class _KunnashBloodAppState extends State<KunnashBloodApp> {
  late final LedgerController _controller;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? LedgerController();
    if (!_controller.initialized) {
      _controller.init();
    }
  }

  @override
  void dispose() {
    if (widget.controller == null) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'عمر كناش',
      debugShowCheckedModeBanner: false,
      theme: buildKunnashTheme(),
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: HomeScreen(controller: _controller),
      ),
    );
  }
}
