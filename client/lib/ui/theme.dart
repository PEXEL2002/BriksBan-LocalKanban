import 'package:briksban/data/database.dart';

import 'dart:ui' show PointMode;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Tokeny kolorów interfejsu. Tło aplikacji (nazwa `voidBg`, bo `void` to słowo kluczowe Dart).
const voidBg = Color(0xFF090A0F);
/// Kropka siatki tła: #E6E8EE, alfa 0.035.
const gridDot = Color(0x09E6E8EE); // #E6E8EE, alfa 0.035
/// Powierzchnie: pasek nawigacji i pola, górny i dolny kolor gradientu karty.
const capsule = Color(0xFF111318);
const cardTop = Color(0xFF171A23);
const cardBottom = Color(0xFF11131A);
/// Obrysy i separatory oraz tło ścieżki (suwak, paski).
const rule = Color(0xFF252936);
const track = Color(0xFF1E2230);
/// Tekst podstawowy i przygaszony.
const ink = Color(0xFFE6E8EE);
const muted = Color(0xFF8A90A2);
/// Akcent: neonowy pomarańcz oraz kolory płomienia (gradient [flame]).
const neon = Color(0xFFFF5A1F);
const flameA = Color(0xFFFF4D00);
const flameB = Color(0xFFFF8A00);
/// Alarm i niebezpieczeństwo (P0, usuwanie).
const alert = Color(0xFFFF4D2E);
const danger = Color(0xFFFF3B30);
/// Ostrzeżenie, chłodny akcent (P1), sukces (Done) i stan offline.
const amber = Color(0xFFFFB020);
const cool = Color(0xFF6FB7C9);
const ok = Color(0xFF4FC3A1);
const offline = Color(0xFFA35B57);

/// Gradient płomienia dla elementów akcentowych.
const flame = LinearGradient(colors: [flameA, flameB]);

/// Jedyna poświata w interfejsie: cień w kolorze [neon] o danej przezroczystości i rozmyciu.
List<BoxShadow> glow({double alpha = 0.35, double blur = 14}) => [
  BoxShadow(
    color: neon.withValues(alpha: alpha),
    blurRadius: blur,
    spreadRadius: -2,
  ),
];

/// Kafelek Bento: gradient karty, promień 16, obrys 1 px w kolorze [border].
///
/// Opcjonalny [shadow] służy np. do poświaty [glow].
BoxDecoration bento({Color border = rule, List<BoxShadow>? shadow}) =>
    BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [cardTop, cardBottom],
      ),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: border),
      boxShadow: shadow,
    );

/// Styl monospace z cyframi tabelarycznymi (liczniki, daty, procenty).
const mono = TextStyle(
  fontFamily: 'Consolas',
  fontFamilyFallback: ['Cascadia Mono', 'monospace'],
  fontSize: 12,
  fontWeight: FontWeight.w500,
  fontFeatures: [FontFeature.tabularFigures()],
);

/// Kolor statusu zadania.
Color statusColor(TaskStatus s) => switch (s) {
  TaskStatus.plan => muted,
  TaskStatus.inProgress => neon,
  TaskStatus.done => ok,
};

/// Etykieta statusu zadania.
String statusLabel(TaskStatus s) => switch (s) {
  TaskStatus.plan => 'Plan',
  TaskStatus.inProgress => 'In Progress',
  TaskStatus.done => 'Done',
};

/// Krótka etykieta priorytetu: P0..P4.
String priorityLabel(TaskPriority p) => 'P${p.index}';

/// Pełny opis priorytetu (podpowiedź na przycisku).
String priorityName(TaskPriority p) => switch (p) {
  TaskPriority.p0 => 'P0, pilne',
  TaskPriority.p1 => 'P1, zwykłe',
  TaskPriority.p2 => 'P2, niższe',
  TaskPriority.p3 => 'P3, niskie',
  TaskPriority.p4 => 'P4, najniższe',
};

/// Kolor priorytetu.
Color priorityColor(TaskPriority p) => switch (p) {
  // Tylko P0 jest alarmowe; P1 to zwykłe zadanie w chłodnym niebieskim, niższe coraz bardziej szare.
  TaskPriority.p0 => danger,
  TaskPriority.p1 => cool,
  TaskPriority.p2 => const Color(0xFF8FA3B8),
  TaskPriority.p3 => muted,
  TaskPriority.p4 => const Color(0xFF5E6475),
};

/// Ikona Material dla ikony kategorii.
IconData categoryIconData(CategoryIcon i) => switch (i) {
  CategoryIcon.work => Icons.work_outline,
  CategoryIcon.home => Icons.home_outlined,
  CategoryIcon.shopping => Icons.shopping_cart_outlined,
  CategoryIcon.study => Icons.school_outlined,
  CategoryIcon.mail => Icons.mail_outline,
  CategoryIcon.health => Icons.favorite_border,
  CategoryIcon.finance => Icons.account_balance_wallet_outlined,
  CategoryIcon.sport => Icons.fitness_center,
  CategoryIcon.code => Icons.code,
  CategoryIcon.other => Icons.label_outline,
};

/// Polska nazwa ikony kategorii.
String categoryIconLabel(CategoryIcon i) => switch (i) {
  CategoryIcon.work => 'Praca',
  CategoryIcon.home => 'Dom',
  CategoryIcon.shopping => 'Zakupy',
  CategoryIcon.study => 'Nauka',
  CategoryIcon.mail => 'Poczta',
  CategoryIcon.health => 'Zdrowie',
  CategoryIcon.finance => 'Finanse',
  CategoryIcon.sport => 'Sport',
  CategoryIcon.code => 'Kod',
  CategoryIcon.other => 'Inne',
};

/// Paleta kolorów kategorii do wyboru w dialogu; `null` = kolor wynikający z ikony.
const categoryPalette = <String?>[
  null,
  '#FFB020',
  '#3DD6D0',
  '#5B8CFF',
  '#B07CFF',
  '#FF4D8D',
  '#3DDC97',
  '#C7CCD6',
];

/// Kolor kategorii: zapisany [hex] (`#RRGGBB`), a gdy `null`, stały kolor przypisany [icon].
///
/// Jedno źródło dla pigułki na karcie, paska filtrów, Ustawień i dialogu.
Color categoryColor(String? hex, CategoryIcon icon) {
  final v = hex == null ? null : int.tryParse(hex.substring(1), radix: 16);
  return v == null ? categoryIconColor(icon) : Color(0xFF000000 | v);
}

/// Domyślny kolor ikony kategorii, gdy kategoria nie ma własnego koloru.
Color categoryIconColor(CategoryIcon i) => switch (i) {
  CategoryIcon.work => const Color(0xFF5B8CFF),
  CategoryIcon.home => const Color(0xFFE8A66A),
  CategoryIcon.shopping => const Color(0xFF3DD6D0),
  CategoryIcon.study => const Color(0xFFB07CFF),
  CategoryIcon.mail => const Color(0xFF6FB7C9),
  CategoryIcon.health => const Color(0xFFFF4D8D),
  CategoryIcon.finance => const Color(0xFF3DDC97),
  CategoryIcon.sport => const Color(0xFFFF8A3D),
  CategoryIcon.code => const Color(0xFF9BE36B),
  CategoryIcon.other => const Color(0xFFC7CCD6),
};

/// Data w formacie `d.MM.yyyy`.
String formatDate(DateTime d) => DateFormat('d.MM.yyyy').format(d);

/// Dzisiejsza data bez godziny (północ czasu lokalnego).
DateTime today() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

/// Tło aplikacji: voidBg z siatką kropek 1 px co 24 px.
class GridBackground extends StatelessWidget {
  const GridBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: voidBg,
    child: CustomPaint(painter: const _GridPainter(), child: child),
  );
}

/// Rysuje kropki siatki co 24 px, z przesunięciem 12 px.
class _GridPainter extends CustomPainter {
  const _GridPainter();
  @override
  void paint(Canvas canvas, Size s) {
    final pts = <Offset>[
      for (var y = 12.0; y < s.height; y += 24)
        for (var x = 12.0; x < s.width; x += 24) Offset(x, y),
    ];
    canvas.drawPoints(
      PointMode.points,
      pts,
      Paint()
        ..color = gridDot
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_) => false;
}

/// Buduje ciemny motyw Material 3 z tokenami BriksBan.
///
/// Tło Scaffold jest przezroczyste, żeby widoczna była siatka z [GridBackground].
/// Przyciski mają kształt pigułki, karty i dialogi promień 16.
ThemeData buildTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: neon,
    onPrimary: voidBg,
    secondary: muted,
    onSecondary: voidBg,
    secondaryContainer: rule,
    onSecondaryContainer: ink,
    error: danger,
    onError: voidBg,
    surface: cardBottom,
    onSurface: ink,
    onSurfaceVariant: muted,
    surfaceContainerLowest: voidBg,
    surfaceContainerLow: capsule,
    surfaceContainer: capsule,
    surfaceContainerHigh: cardTop,
    surfaceContainerHighest: cardTop,
    outline: rule,
    outlineVariant: rule,
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: Brightness.dark,
  );
  final t = base.textTheme.apply(bodyColor: ink, displayColor: ink);
  final shape16 = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(16),
    side: const BorderSide(color: rule),
  );
  OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(color: c, width: w),
  );
  return base.copyWith(
    scaffoldBackgroundColor: Colors.transparent,
    focusColor: neon.withValues(alpha: 0.25),
    textTheme: t.copyWith(
      titleLarge: t.titleLarge?.copyWith(
        fontSize: 22,
        fontWeight: FontWeight.w600,
      ),
      titleMedium: t.titleMedium?.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
      bodyMedium: t.bodyMedium?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w400,
      ),
      labelSmall: t.labelSmall?.copyWith(
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
    ),
    appBarTheme: const AppBarThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: cardBottom,
      surfaceTintColor: Colors.transparent,
      shape: shape16,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: cardTop,
      surfaceTintColor: Colors.transparent,
      shape: shape16,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: cardTop,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(color: rule),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: cardTop,
      surfaceTintColor: Colors.transparent,
      shape: shape16,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: cardTop,
      contentTextStyle: const TextStyle(color: ink),
      shape: const StadiumBorder(side: BorderSide(color: rule)),
    ),
    dividerTheme: const DividerThemeData(color: rule, space: 1, thickness: 1),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: capsule,
      border: border(rule),
      enabledBorder: border(rule),
      focusedBorder: border(neon, 2),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: const StadiumBorder()),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: const StadiumBorder(),
        side: const BorderSide(color: rule),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: const StadiumBorder()),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        backgroundColor: capsule,
        selectedBackgroundColor: neon.withValues(alpha: 0.18),
        selectedForegroundColor: ink,
        foregroundColor: muted,
        side: const BorderSide(color: rule),
      ),
    ),
    chipTheme: const ChipThemeData(
      backgroundColor: capsule,
      selectedColor: rule,
      shape: StadiumBorder(side: BorderSide(color: rule)),
      side: BorderSide(color: rule),
    ),
  );
}
