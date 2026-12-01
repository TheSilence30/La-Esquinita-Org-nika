import 'package:esquinita_core/esquinita_core.dart';
import 'package:test/test.dart';

void main() {
  final product = uuidV7();
  AdjustLine line(int qty, {String? lot, AdjustReason? reason, String? p}) =>
      AdjustLine(
        id: uuidV7(),
        movementId: uuidV7(),
        productId: p ?? product,
        lotId: lot,
        qtyMilli: qty,
        reason: reason,
      );
  AdjustStock adjust(
    AdjustReason reason,
    List<AdjustLine> lines, {
    List<NewLot> lots = const [],
    int? cost,
  }) => AdjustStock(
    adjustmentId: uuidV7(),
    reason: reason,
    lines: lines,
    newLots: lots,
    unitCostCents: cost,
  );

  test('a new lot with its quantity, cost, and the lot assignment of the '
      'stock without lot survives JSON', () {
    final lot = uuidV7();
    final a = adjust(
      AdjustReason.entry,
      [
        line(24000, lot: lot),
        // «¿Son de este lote?»: 3 sold without lot came from this lot.
        line(3000, reason: AdjustReason.lotAssignment),
        line(-3000, lot: lot, reason: AdjustReason.lotAssignment),
      ],
      lots: [
        NewLot(
          id: lot,
          productId: product,
          lotCode: 'L-0425',
          expiresOn: '2027-04-30',
        ),
      ],
      cost: 850,
    );
    expect(a.problems(), isEmpty);
    expect(a.lowersStock, isFalse); // an entry: no PIN (user, 2026-12-01)
    final back = AdjustStock.fromPayload(a.toPayload());
    expect(back.toPayload(), a.toPayload());
    expect(back.reasonOf(back.lines[1]), AdjustReason.lotAssignment);
  });

  test('what takes stock out needs the PIN: losses, internal use, samples '
      'and corrections down', () {
    for (final r in [
      AdjustReason.lossDamaged,
      AdjustReason.lossExpired,
      AdjustReason.lossOther,
      AdjustReason.internalUse,
      AdjustReason.sample,
      AdjustReason.correction,
    ]) {
      final a = adjust(r, [line(-1000)]);
      expect(a.problems(), isEmpty, reason: r.code);
      expect(a.lowersStock, isTrue, reason: r.code);
    }
    expect(adjust(AdjustReason.correction, [line(2000)]).lowersStock, isFalse);
  });

  test('direction rules per reason', () {
    expect(adjust(AdjustReason.lossDamaged, [line(1000)]).problems(), [
      '«Merma: dañado» solo descuenta stock.',
    ]);
    expect(adjust(AdjustReason.entry, [line(-1000)]).problems(), [
      'Un ingreso solo suma stock.',
    ]);
    expect(adjust(AdjustReason.correction, [line(0)]).problems(), [
      'La cantidad no puede ser 0.',
    ]);
  });

  test(
    'a lot assignment never changes the total, and only inside an entry',
    () {
      expect(
        adjust(AdjustReason.entry, [
          line(1000, lot: uuidV7()),
          line(2000, reason: AdjustReason.lotAssignment),
        ]).problems(),
        ['«Asignar a lote» no cambia el total del producto.'],
      );
      expect(
        adjust(AdjustReason.correction, [
          line(-1000, reason: AdjustReason.lotAssignment),
          line(1000, lot: uuidV7(), reason: AdjustReason.lotAssignment),
        ]).problems(),
        ['«Asignar a lote» va dentro de un ingreso.'],
      );
    },
  );

  test('the cost goes only in an entry of one product', () {
    expect(
      adjust(AdjustReason.correction, [line(1000)], cost: 500).problems(),
      ['El costo solo va en un ingreso.'],
    );
    expect(
      adjust(AdjustReason.entry, [
        line(1000),
        line(1000, p: uuidV7()),
      ], cost: 500).problems(),
      ['El costo va en un ingreso de un solo producto.'],
    );
  });

  test('a new lot needs its code, a real date and a quantity', () {
    final lot = uuidV7();
    expect(
      adjust(
        AdjustReason.entry,
        [line(1000)],
        lots: [
          NewLot(
            id: lot,
            productId: product,
            lotCode: ' ',
            expiresOn: '2027-02-31x',
          ),
        ],
      ).problems(),
      [
        'Escribe el lote (hasta 40 caracteres).',
        'Fecha de vencimiento no válida: 2027-02-31x.',
        'El lote   no tiene cantidad.',
      ],
    );
  });

  test('moving average (§3.4): weighted, rounded; stock at 0 or below takes '
      'the new cost', () {
    // 10 und at S/ 8.50 + 10 und at S/ 9.00 → S/ 8.75.
    expect(
      movingAverage(
        onHandMilli: 10000,
        avgCents: 850,
        qtyMilli: 10000,
        costCents: 900,
      ),
      875,
    );
    // 2 und at 1.00 + 1 und at 2.00 = 4/3 → 1.33.
    expect(
      movingAverage(
        onHandMilli: 2000,
        avgCents: 100,
        qtyMilli: 1000,
        costCents: 200,
      ),
      133,
    );
    expect(
      movingAverage(
        onHandMilli: -3000,
        avgCents: 850,
        qtyMilli: 5000,
        costCents: 990,
      ),
      990,
    );
  });
}
