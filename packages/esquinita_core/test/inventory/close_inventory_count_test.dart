import 'package:esquinita_core/esquinita_core.dart';
import 'package:test/test.dart';

void main() {
  final product = uuidV7();
  final user = uuidV7();
  CountLine line({int expected = 10000, int counted = 9000, String? lot}) =>
      CountLine(
        id: uuidV7(),
        movementId: uuidV7(),
        productId: product,
        lotId: lot,
        expectedMilli: expected,
        countedMilli: counted,
        countedAt: DateTime.utc(2026, 12, 2, 9, 30),
        countedBy: user,
        pulledAt: DateTime.utc(2026, 12, 2, 9, 29),
      );
  CloseInventoryCount count(
    List<CountLine> lines, {
    CountScope scope = CountScope.all,
    String? category,
    List<NewLot> lots = const [],
  }) => CloseInventoryCount(
    countId: uuidV7(),
    scope: scope,
    categoryId: category,
    openedAt: DateTime.utc(2026, 12, 1, 18),
    lines: lines,
    newLots: lots,
  );

  test('a count with a lot found on the shelf survives JSON; the difference '
      'is counted − expected', () {
    final lot = uuidV7();
    final c = count(
      [line(), line(expected: 0, counted: 6000, lot: lot)],
      scope: CountScope.category,
      category: uuidV7(),
      lots: [NewLot(id: lot, productId: product, lotCode: 'L-9')],
    );
    expect(c.problems(), isEmpty);
    final back = CloseInventoryCount.fromPayload(c.toPayload());
    expect(back.toPayload(), c.toPayload());
    expect([for (final l in back.lines) l.differenceMilli], [-1000, 6000]);
    expect(back.lines.first.countedAt, DateTime.utc(2026, 12, 2, 9, 30));
  });

  test('rules: one line per product and lot, nothing negative, the '
      'category of a category count', () {
    final l = line();
    expect(
      count([l, l]).problems(),
      contains('Un producto y lote está dos veces en el conteo.'),
    );
    expect(count([line(counted: -1)]).problems(), [
      'Lo contado no puede ser negativo.',
    ]);
    expect(count([line()], scope: CountScope.category).problems(), [
      'El conteo por categoría necesita su categoría.',
    ]);
    expect(count([]).problems(), ['No hay nada contado.']);
    expect(count([line(counted: 0)]).problems(), isEmpty); // «No hay (0)»
  });
}
