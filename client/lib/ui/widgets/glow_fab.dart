import 'package:briksban/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Przycisk `+` (nowe zadanie) z pomarańczową poświatą.
class GlowFab extends StatelessWidget {
  const GlowFab({super.key, required this.onPressed});

  /// Wywoływane po dotknięciu przycisku.
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Nowe zadanie',
    child: Semantics(
      button: true,
      label: 'Nowe zadanie',
      excludeSemantics: true,
      child: Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          gradient: flame,
          borderRadius: BorderRadius.circular(18),
          boxShadow: glow(alpha: 0.5, blur: 20),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            focusColor: ink.withValues(alpha: 0.3),
            onTap: onPressed,
            child: const Icon(Icons.add, color: voidBg),
          ),
        ),
      ),
    ),
  );
}
