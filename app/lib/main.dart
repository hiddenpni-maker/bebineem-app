import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'screens/home_screen.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const BebineemApp());
}

class BebineemApp extends StatelessWidget {
  const BebineemApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ببینیم',
      debugShowCheckedModeBanner: false,
      theme: Fox.theme(),
      locale: const Locale('fa'),
      builder: (BuildContext context, Widget? child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const HomeScreen(),
    );
  }
}