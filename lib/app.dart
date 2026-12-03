import 'package:flutter/material.dart';
import 'core/theme/omni_theme.dart';
import 'features/shell/omni_shell.dart';

class OmniVerseApp extends StatelessWidget {
  final bool checkUpdateOnLaunch;

  const OmniVerseApp({super.key, this.checkUpdateOnLaunch = true});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'OmniVerse',
      debugShowCheckedModeBanner: false,
      theme: OmniTheme.darkTheme(),
      home: OmniShell(checkUpdateOnLaunch: checkUpdateOnLaunch),
    );
  }
}
