import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'state/providers.dart';

class FieldBookApp extends ConsumerWidget {
  const FieldBookApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(sessionProvider) != null;
    return MaterialApp(
      title: 'FieldBook',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF1E6F5C),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorSchemeSeed: const Color(0xFF1E6F5C),
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: signedIn ? const HomeShell() : const LoginScreen(),
    );
  }
}
