import 'package:briksban/data/database.dart';
import 'package:briksban/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

/// Pigułka z ikoną i nazwą kategorii.
///
/// Kolor kategorii pojawia się tylko na ikonie, reszta pozostaje neutralna.
class CategoryTag extends StatelessWidget {
  const CategoryTag(this.category, {super.key});

  /// Kategoria do pokazania.
  final Category category;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: const ShapeDecoration(color: track, shape: StadiumBorder()),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          categoryIconData(category.icon),
          size: 14,
          color: categoryColor(category.color, category.icon),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            category.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: ink,
            ),
          ),
        ),
      ],
    ),
  );
}
