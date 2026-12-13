import 'package:briksban/data/database.dart';
import 'package:briksban/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Znacznik „Bez kategorii” w zbiorze wybranych id.
const noCategory = '';

/// Czy zadanie z kategorią [c] przechodzi filtr [sel].
///
/// Pusty zbiór oznacza brak filtra (wszystkie). [c] równe `null` (brak lub
/// usunięta kategoria) pasuje tylko do [noCategory].
bool categoryMatches(Set<String> sel, Category? c) =>
    sel.isEmpty || sel.contains(c?.id ?? noCategory);

/// Kapsuła filtra o wysokości 34, wspólna dla pasków kategorii, statusu, priorytetu i terminu.
class FilterPill extends StatelessWidget {
  const FilterPill({
    super.key,
    required this.label,
    required this.active,
    required this.onTap,
    this.icon,
    this.iconColor,
  });

  /// Tekst kapsuły; służy też jako etykieta dla czytników ekranu.
  final String label;

  /// Czy filtr jest włączony (neonowy obrys i tło).
  final bool active;

  /// Wywoływane po dotknięciu kapsuły.
  final VoidCallback onTap;

  /// Opcjonalna ikona przed tekstem.
  final IconData? icon;

  /// Kolor [icon]; domyślnie wyciszony.
  final Color? iconColor;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: active,
    excludeSemantics: true,
    label: label,
    child: Material(
      color: active ? neon.withValues(alpha: 0.10) : Colors.transparent,
      shape: StadiumBorder(side: BorderSide(color: active ? neon : rule)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: iconColor ?? muted),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(fontSize: 13, color: active ? ink : muted),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Poziomo przewijany rząd kapsuł z odstępem 8.
class PillRow extends StatelessWidget {
  const PillRow(this.children, {super.key});

  /// Kapsuły w kolejności od lewej.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          for (final (i, c) in children.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            c,
          ],
        ],
      ),
    ),
  );
}

/// Wielokrotny wybór kategorii: „Wszystkie”, każda kategoria i „Bez kategorii”.
class CategoryFilter extends StatelessWidget {
  const CategoryFilter({
    super.key,
    required this.categories,
    required this.selected,
    required this.onChanged,
  });

  /// Dostępne kategorie, po jednej kapsule na każdą.
  final List<Category> categories;

  /// Id wybranych kategorii (lub [noCategory]); pusty zbiór = wszystkie.
  final Set<String> selected;

  /// Wywoływane z nowym zbiorem po każdej zmianie wyboru.
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget pill(String id, String label, [Category? c]) => FilterPill(
      label: label,
      active: selected.contains(id),
      icon: c == null ? null : categoryIconData(c.icon),
      iconColor: c == null ? null : categoryColor(c.color, c.icon),
      onTap: () => onChanged(
        selected.contains(id) ? ({...selected}..remove(id)) : {...selected, id},
      ),
    );
    return PillRow([
      FilterPill(
        label: 'Wszystkie',
        active: selected.isEmpty,
        onTap: () => onChanged({}),
      ),
      for (final c in categories) pill(c.id, c.name, c),
      pill(noCategory, 'Bez kategorii'),
    ]);
  }
}
