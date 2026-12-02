import 'package:flutter/material.dart';

import 'detection_screen.dart';
import 'ticket_scan_screen.dart';
import 'settings_screen.dart';
import 'voice_assistant.dart';
import 'haptic_engine.dart';
import 'ticket_parser.dart';

void main() => runApp(const RailynxApp());

class RailynxApp extends StatelessWidget {
  const RailynxApp({super.key});

  static const Color ink = Color(0xFFF4F7F8);
  static const Color background = Color(0xFF0A0F14);
  static const Color surface = Color(0xFF111920);
  static const Color surfaceHigh = Color(0xFF18232C);
  static const Color accent = Color(0xFF45E0A3);
  static const Color accentDark = Color(0xFF173D31);
  static const Color warning = Color(0xFFFFB454);
  static const Color danger = Color(0xFFFF6673);

  @override
  Widget build(BuildContext context) {
    final scheme = const ColorScheme.dark(
      primary: accent,
      onPrimary: Color(0xFF062116),
      secondary: Color(0xFF7DE7FF),
      onSecondary: Color(0xFF062027),
      surface: surface,
      onSurface: ink,
      error: danger,
      onError: Color(0xFF2B0005),
    );

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'RAILYNX',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: scheme,
        scaffoldBackgroundColor: background,
        fontFamily: 'sans',
        appBarTheme: const AppBarTheme(
          backgroundColor: background,
          foregroundColor: ink,
          elevation: 0,
          centerTitle: false,
          titleTextStyle: TextStyle(
            color: ink,
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
          ),
        ),
        cardTheme: CardThemeData(
          color: surface,
          elevation: 0,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(24)),
            side: BorderSide(color: Color(0xFF23313B)),
          ),
        ),
        navigationBarTheme: const NavigationBarThemeData(
          backgroundColor: Color(0xFF0D141A),
          indicatorColor: accentDark,
          elevation: 0,
          height: 76,
          labelTextStyle: WidgetStatePropertyAll(
            TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: Color(0xFF062116),
            minimumSize: const Size.fromHeight(54),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            textStyle: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: surfaceHigh,
            foregroundColor: ink,
            elevation: 0,
            minimumSize: const Size.fromHeight(52),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: Color(0xFF2A3944)),
            ),
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: ink,
            minimumSize: const Size.fromHeight(52),
            side: const BorderSide(color: Color(0xFF2A3944)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
          ),
        ),
        progressIndicatorTheme: const ProgressIndicatorThemeData(
          color: accent,
          linearTrackColor: Color(0xFF26333C),
        ),
        dividerTheme: const DividerThemeData(
          color: Color(0xFF23313B),
          thickness: 1,
          space: 1,
        ),
        chipTheme: ChipThemeData(
          backgroundColor: surfaceHigh,
          selectedColor: accentDark,
          side: const BorderSide(color: Color(0xFF2A3944)),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          labelStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      home: const HomeShell(),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  final VoiceAssistant _voice = VoiceAssistant();
  final HapticEngine _haptics = HapticEngine();

  int _tab = 0;
  ParsedTicket? _ticket;

  @override
  Widget build(BuildContext context) {
    final screens = [
      DetectionScreen(
        voice: _voice,
        haptics: _haptics,
        confirmedTrainNumber: _ticket?.trainNumber,
        confirmedCoachId: _ticket?.coach,
      ),
      TicketScreen(
        onTicketParsed: (t) => setState(() => _ticket = t),
      ),
      SettingsScreen(
        voice: _voice,
        haptics: _haptics,
      ),
    ];

    return Scaffold(
      body: IndexedStack(
        index: _tab,
        children: screens,
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) {
          _haptics.fire(HapticEvent.menuTick);
          setState(() => _tab = i);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.radar_outlined),
            selectedIcon: Icon(Icons.radar),
            label: 'Detect',
          ),
          NavigationDestination(
            icon: Icon(Icons.confirmation_number_outlined),
            selectedIcon: Icon(Icons.confirmation_number),
            label: 'Ticket',
          ),
          NavigationDestination(
            icon: Icon(Icons.tune_outlined),
            selectedIcon: Icon(Icons.tune),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}

