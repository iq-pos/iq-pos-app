import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_frontend/models/modifier_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/services/offline_sync_service.dart';
import 'package:flutter_frontend/utils/cart_signature.dart';
import 'package:flutter_frontend/utils/proportional_price.dart';
import 'package:flutter_frontend/widgets/cart_line_total.dart';
import 'package:flutter_frontend/widgets/offline_sync_conflict_dialog.dart';

void main() {
  group('allocateProportionalItemPrice', () {
    const mods = [
      ProportionalModInput(name: 'Cheese', originalUnitPrice: 5.0, quantity: 1),
      ProportionalModInput(name: 'Sugar', originalUnitPrice: 5.0, quantity: 1),
    ];

    test('₹20 -> ₹5 reduces base and modifiers by 75% proportionally', () {
      final res = allocateProportionalItemPrice(
        originalBasePrice: 10.0,
        originalModifiers: mods,
        targetUnitPrice: 5.0,
      );
      expect(res.basePrice, 2.50);
      expect(res.modifierUnitPrices, [1.25, 1.25]);
      expect(res.modifiersTotal, 2.50);
      expect(res.unitTotal, 5.00);
    });

    test('₹20 -> ₹10 reduces base and modifiers by 50%', () {
      final res = allocateProportionalItemPrice(
        originalBasePrice: 10.0,
        originalModifiers: mods,
        targetUnitPrice: 10.0,
      );
      expect(res.basePrice, 5.00);
      expect(res.modifierUnitPrices, [2.50, 2.50]);
      expect(res.unitTotal, 10.00);
    });

    test('₹20 -> ₹30 scales up by 50%', () {
      final res = allocateProportionalItemPrice(
        originalBasePrice: 10.0,
        originalModifiers: mods,
        targetUnitPrice: 30.0,
      );
      expect(res.basePrice, 15.00);
      expect(res.modifierUnitPrices, [7.50, 7.50]);
      expect(res.unitTotal, 30.00);
    });

    test('₹20 -> ₹0 sets all parts to 0.00', () {
      final res = allocateProportionalItemPrice(
        originalBasePrice: 10.0,
        originalModifiers: mods,
        targetUnitPrice: 0.0,
      );
      expect(res.basePrice, 0.00);
      expect(res.modifierUnitPrices, [0.00, 0.00]);
      expect(res.unitTotal, 0.00);
    });

    test('₹30 -> ₹10 absorbs 1-paisa remainder into base price', () {
      final res = allocateProportionalItemPrice(
        originalBasePrice: 10.0,
        originalModifiers: const [
          ProportionalModInput(name: 'Cheese', originalUnitPrice: 10.0),
          ProportionalModInput(name: 'Sugar', originalUnitPrice: 10.0),
        ],
        targetUnitPrice: 10.0,
      );
      expect(res.basePrice, 3.34);
      expect(res.modifierUnitPrices, [3.33, 3.33]);
      expect(res.unitTotal, 10.00);
    });
  });

  group('ReceiptItem structured adjusted modifier prices', () {
    test('prefers structured adjusted modifier prices over stale product_name text', () {
      final item = ReceiptItem.fromOrderItem({
        'id': 1,
        'product_id': 12,
        'product_name': 'Pizza\n• Cheese (+₹5.00)\n• Sugar (+₹5.00)',
        'quantity': 1,
        'price': 5.0,
        'base_price': 2.5,
        'modifiers_total': 2.5,
        'line_total': 5.0,
        'modifiers': [
          {'modifier_id': 501, 'modifier_name': 'Cheese', 'unit_price': 1.25, 'quantity': 1},
          {'modifier_id': 502, 'modifier_name': 'Sugar', 'unit_price': 1.25, 'quantity': 1},
        ],
      }, 0);

      expect(item.lineTotal, 5.0);
      expect(item.selectedModifiers.length, 2);
      expect(item.selectedModifiers[0].name, contains('1.25'));
      expect(item.selectedModifiers[1].name, contains('1.25'));
      expect(item.rawSubLines.join('\n'), isNot(contains('5.00')));
      expect(item.rawSubLines.join('\n'), contains('1.25'));
    });

    test('combo receipt rebuilds subLines with adjusted modifier prices', () {
      final item = ReceiptItem.fromOrderItem({
        'id': 2,
        'product_id': 99,
        'product_name': 'Meal Combo\n> Burger\n  • Cheese (+₹5.00)',
        'quantity': 1,
        'price': 10.0,
        'base_price': 7.5,
        'modifiers_total': 2.5,
        'line_total': 10.0,
        'combo_items': [
          {
            'included_product_id': 201,
            'name': 'Burger',
            'modifiers': [
              {'modifier_id': 501, 'modifier_name': 'Cheese', 'unit_price': 2.5, 'quantity': 1},
            ],
          },
        ],
      }, 0);

      expect(item.rawSubLines.join('\n'), contains('2.50'));
      expect(item.rawSubLines.join('\n'), isNot(contains('5.00')));
    });
  });

  test('reconcileCartItemWithCatalog keeps adjusted modifier prices when overridden', () {
    final prod = ProductModel(id: 12, name: 'Pizza', price: 10, categoryName: 'Pizzas');
    final res = reconcileCartItemWithCatalog(
      product: prod,
      modifierEntries: const [
        SelectedModifierEntry(
          modifierSetId: 50,
          modifierId: 501,
          modifierName: 'Cheese',
          unitPrice: 1.25,
          originalUnitPrice: 5.0,
          quantity: 1,
        ),
      ],
      comboSelections: const [],
      legacyModifiers: const [],
      currentCustomPrice: 5.0,
      allModifiers: const [
        ModifierModel(id: 501, name: 'Cheese', price: 5.0, status: 'Active'),
      ],
      allModifierSets: const [],
      productLookup: (_) => prod,
      isPriceOverridden: true,
    );

    expect(res.customPrice, 5.0);
    expect(res.modifierEntries.first.unitPrice, 1.25);
  });

  testWidgets('Price Update dialog displays live proportional breakdown preview', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CartLineTotal(
            total: 20.0,
            productName: 'Pizza',
            quantity: 1,
            originalBasePrice: 10.0,
            proportionalModifiers: const [
              ProportionalModInput(name: 'Cheese', originalUnitPrice: 5.0),
              ProportionalModInput(name: 'Sugar', originalUnitPrice: 5.0),
            ],
            onTotalChanged: (_) {},
          ),
        ),
      ),
    );

    await tester.tap(find.byType(CartLineTotal));
    await tester.pumpAndSettle();

    expect(find.textContaining('Base ₹10.00'), findsOneWidget);
    expect(find.textContaining('Cheese ₹5.00'), findsOneWidget);
    expect(find.textContaining('Sugar ₹5.00'), findsOneWidget);

    await tester.tap(find.text('5'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Base ₹2.50'), findsOneWidget);
    expect(find.textContaining('Cheese ₹1.25'), findsOneWidget);
    expect(find.textContaining('Sugar ₹1.25'), findsOneWidget);
  });

  testWidgets('OfflineSyncConflictDialog shows line prices for ₹5.00 vs ₹20.00', (tester) async {
    final conflict = OfflineOmittedOrderInfo(
      clientOrderUuid: 'uuid-1',
      orderNumber: 'ORD-500',
      tableId: 1,
      tableName: 'Table 1',
      occupiedByOrder: 'ORD-500',
      error: 'Conflict detected',
      primaryItemCount: 1,
      subItemCount: 1,
      mergedItemCount: 2,
      primaryOrder: {'grand_total': 5.0, 'payable_amount': 5.0},
      serverOrder: {
        'grand_total': 20.0,
        'payable_amount': 20.0,
        'last_terminal_name': 'Sub-Terminal 1',
      },
      primaryAddedItems: [
        {'product_name': 'Pizza', 'quantity': 1, 'price': 5.0},
      ],
      subAddedItems: [
        {'product_name': 'Pizza', 'quantity': 1, 'price': 20.0},
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OfflineSyncConflictDialog(
            conflict: conflict,
            index: 1,
            total: 1,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('• 1x Pizza — ₹5.00'), findsOneWidget);
    expect(find.text('• 1x Pizza — ₹20.00'), findsOneWidget);
  });
}
