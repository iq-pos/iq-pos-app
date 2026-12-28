import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_frontend/models/product_variation_model.dart';
import 'package:flutter_frontend/widgets/inventory_variation_section.dart';

void main() {
  testWidgets(
      'InventoryVariationSection overrides dark app theme with clean light theme',
      (tester) async {
    final sampleVariation = ProductVariationModel(
      id: 1,
      productId: 10,
      variationKey: '1:10',
      combinationLabel: 'Small - Black',
      sku: 'SKU-SM-BLK',
      barcode: '1234567890',
      price: 120.0,
      trackStock: true,
      stock: 15,
      stockStatus: 'InStock',
      status: 'Active',
      isDefault: true,
      options: const [
        VariationOptionModel(
          attributeId: 1,
          attributeName: 'Size',
          optionId: 10,
          optionName: 'Small',
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark().copyWith(
          inputDecorationTheme: const InputDecorationTheme(
            filled: true,
            fillColor: Color(0xFF162032),
          ),
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: InventoryVariationSection(
              productId: 10,
              hasVariations: true,
              selectedAttrIds: const [],
              selectedOptionsByAttr: const {},
              variations: [sampleVariation],
              defaultPrice: 120.0,
              defaultTrackStock: true,
              defaultStock: 10,
              onChanged: (_, _, _, _) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Inner theme inside InventoryVariationSection must be light, not dark.
    final skuField = tester.widget<TextField>(
      find.descendant(
        of: find.byKey(const ValueKey('v_sku_1:10_SKU-SM-BLK')),
        matching: find.byType(TextField),
      ),
    );
    expect(skuField.decoration?.fillColor, const Color(0xFFF9FAFB));
    expect(skuField.style?.color, const Color(0xFF111827));

    // ActionChip must use white background, not dark surface.
    final presetSizeChip = tester.widget<ActionChip>(
      find.ancestor(
        of: find.text('+ Preset Size'),
        matching: find.byType(ActionChip),
      ),
    );
    expect(presetSizeChip.backgroundColor, Colors.white);

    // Status DropdownButton menu must use white background.
    final dropdown = tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );
    expect(dropdown.dropdownColor, Colors.white);

    expect(find.text('Small - Black'), findsOneWidget);
    expect(find.text('Default'), findsOneWidget);
  });
}
