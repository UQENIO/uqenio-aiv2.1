import 'package:flutter/material.dart';
import 'core/app_theme.dart';
import 'screens/connect_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const UqenioApp());
}

class UqenioApp extends StatelessWidget {
  const UqenioApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'UQENIO AI',
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        home: const ConnectScreen(),
      );
}
