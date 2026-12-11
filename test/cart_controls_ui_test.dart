import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_frontend/widgets/cart_line_total.dart';
import 'package:flutter_frontend/widgets/cart_quantity_dialog.dart';

void main() {
  Widget wrap(double width, Widget child) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(width: width, child: child),
        ),
      ),
    );
  }

  testWidgets(
    'CartItemControls renders enlarged +, -, qty box, price slot, and outer card',
    (tester) async {
      int decrements = 0;
      int increments = 0;
      int removes = 0;

      await tester.pumpWidget(
        wrap(
          420,
          CartItemHeaderRow(
            productName: 'Rose Milk',
            controls: CartItemControls(
              productName: 'Rose Milk',
              quantity: 2,
              unitPrice: 50,
              lineTotal: 100,
              onDecrement: () => decrements++,
              onIncrement: () => increments++,
              onQuantityChanged: (_) {},
              onTotalChanged: (_) {},
              onRemove: () => removes++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cardSize = tester.getSize(find.byType(CartItemControls));
      final qtyBoxSize = tester.getSize(find.byKey(const ValueKey('cart_qty_box')));
      final minusSize = tester.getSize(find.widgetWithIcon(InkWell, Icons.remove));
      final plusSize = tester.getSize(find.widgetWithIcon(InkWell, Icons.add));
      final priceSize = tester.getSize(find.byType(CartLineTotal));

      expect(cardSize.height, greaterThanOrEqualTo(50));
      expect(qtyBoxSize.width, kCartQtyWidth);
      expect(qtyBoxSize.height, 38);
      expect(minusSize, const Size(38, 38));
      expect(plusSize, const Size(38, 38));
      expect(priceSize, const Size(kCartLineTotalWidth, 38));

      await tester.tap(find.widgetWithIcon(InkWell, Icons.remove));
      await tester.tap(find.widgetWithIcon(InkWell, Icons.add));
      await tester.tap(find.widgetWithIcon(InkWell, Icons.delete_outline_rounded));
      await tester.pump();

      expect(decrements, 1);
      expect(increments, 1);
      expect(removes, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'CartItemHeaderRow lays out without overflow on both 1280px cart (398px) and narrow (320px) widths',
    (tester) async {
      for (final width in [398.0, 320.0]) {
        await tester.pumpWidget(
          wrap(
            width,
            CartItemHeaderRow(
              productName: 'Chicken Sandwitch Extra Crispy',
              controls: CartItemControls(
                productName: 'Chicken Sandwitch Extra Crispy',
                quantity: 12,
                unitPrice: 500,
                lineTotal: 6000,
                onDecrement: () {},
                onIncrement: () {},
                onQuantityChanged: (_) {},
                onTotalChanged: (_) {},
                onRemove: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );
}
