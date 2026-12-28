import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';

void main() {
  final categories = <Map<String, dynamic>>[
    {
      'category_id': 1,
      'category_name': 'Apparel',
      'total_qty': 4,
      'total_refund_qty': 1,
      'total_net_qty': 3,
      'total_amount': 1600.0,
      'total_base_amount': 1600.0,
      'total_modifiers_amount': 0.0,
      'products': [
        {
          'product_id': 10,
          'parent_product_name': 'Polo Shirt',
          'product_name': 'Polo Shirt (Size: M, Colour: Red)',
          'variation_id': 1011,
          'variation_label': 'Size: M, Colour: Red',
          'variation_options': [
            {'attribute_name': 'Size', 'option_name': 'M'},
            {'attribute_name': 'Colour', 'option_name': 'Red'},
          ],
          'unit_price': 500.0,
          'qty_sold': 2,
          'refund_qty': 0,
          'net_qty': 2,
          'net_amount': 1000.0,
          'base_net_amount': 1000.0,
          'modifiers_net_amount': 0.0,
          'modifiers': const [],
        },
        {
          'product_id': 10,
          'parent_product_name': 'Polo Shirt',
          'product_name': 'Polo Shirt (Size: L, Colour: Blue)',
          'variation_id': 1012,
          'variation_label': 'Size: L, Colour: Blue',
          'variation_options': [
            {'attribute_name': 'Size', 'option_name': 'L'},
            {'attribute_name': 'Colour', 'option_name': 'Blue'},
          ],
          'unit_price': 600.0,
          'qty_sold': 2,
          'refund_qty': 1,
          'net_qty': 1,
          'net_amount': 600.0,
          'base_net_amount': 600.0,
          'modifiers_net_amount': 0.0,
          'modifiers': const [],
        },
      ],
    },
    {
      'category_id': 2,
      'category_name': 'Food',
      'total_qty': 2,
      'total_refund_qty': 0,
      'total_net_qty': 2,
      'total_amount': 500.0,
      'total_base_amount': 400.0,
      'total_modifiers_amount': 100.0,
      'products': [
        {
          'product_id': 20,
          'parent_product_name': 'Burger',
          'product_name': 'Burger (Size: M, Colour: Red)',
          'variation_id': 2011,
          'variation_label': 'Size: M, Colour: Red',
          'variation_options': [
            {'attribute_name': 'Size', 'option_name': 'M'},
            {'attribute_name': 'Colour', 'option_name': 'Red'},
          ],
          'unit_price': 250.0,
          'qty_sold': 2,
          'refund_qty': 0,
          'net_qty': 2,
          'net_amount': 500.0,
          'base_net_amount': 400.0,
          'modifiers_net_amount': 100.0,
          'modifiers': [
            {
              'modifier_name': 'Extra Cheese',
              'qty_sold': 2,
              'net_qty': 2,
              'net_amount': 100.0,
            },
          ],
        },
      ],
    },
  ];

  final summary = <String, dynamic>{
    'total_categories': 2,
    'total_products': 3,
    'total_qty': 6,
    'total_refund_qty': 1,
    'total_net_qty': 5,
    'total_product_sales': 2100.0,
  };

  test('Product Report shows exact variation attributes and prices separately on 80mm and 58mm', () {
    final text80 = buildProductReportLines(
      businessName: 'Test Store',
      targetDate: '24-12-2026',
      categories: categories,
      summary: summary,
      paperSize: PaperSize.mm80,
      printedAt: '2026-12-24 18:00',
    ).map((l) => l.text).join('\n');

    expect(text80, contains('Apparel - 4'));
    expect(text80, contains('Polo Shirt'));
    expect(text80, contains('- Size: M'));
    expect(text80, contains('- Colour: Red'));
    expect(text80, contains('Rs 1000.00'));
    expect(text80, contains('- Size: L'));
    expect(text80, contains('- Colour: Blue'));
    expect(text80, contains('Rs 600.00'));
    expect(text80, contains('Food - 2'));
    expect(text80, contains('Burger'));
    expect(text80, contains('Rs 500.00'));
    expect(text80, contains('Rs 2100.00'));

    final bytes58 = buildProductReport(
      businessName: 'Test Store',
      targetDate: '24-12-2026',
      categories: categories,
      summary: summary,
      paperSize: PaperSize.mm58,
      printedAt: '2026-12-24 18:00',
    );
    expect(bytes58, isNotEmpty);
  });

  test('Category Report groups by category, shows variations, modifiers, base, and combined total', () {
    final text80 = buildCategoryReportLines(
      businessName: 'Test Store',
      targetDate: '24-12-2026',
      categories: categories,
      summary: summary,
      paperSize: PaperSize.mm80,
      printedAt: '2026-12-24 18:00',
    ).map((l) => l.text).join('\n');

    expect(text80, contains('CATEGORY REPORT'));
    expect(text80, contains('Apparel - 4'));
    expect(text80, contains('- Size: M'));
    expect(text80, contains('- Colour: Red'));
    expect(text80, contains('- Size: L'));
    expect(text80, contains('- Colour: Blue'));
    expect(text80, contains('Sub Total (Apparel)'));
    expect(text80, contains('Rs 1600.00'));

    expect(text80, contains('Food - 2'));
    expect(text80, contains('Burger'));
    expect(text80, contains('Base'));
    expect(text80, contains('Rs 400.00'));
    expect(text80, contains('> Extra Cheese'));
    expect(text80, contains('Rs 100.00'));
    expect(text80, contains('Rs 500.00')); // combined total = 400 + 100
    expect(text80, contains('Sub Total (Food)'));
    expect(text80, contains('Rs 2100.00'));

    final bytes58 = buildCategoryReport(
      businessName: 'Test Store',
      targetDate: '24-12-2026',
      categories: categories,
      summary: summary,
      paperSize: PaperSize.mm58,
      printedAt: '2026-12-24 18:00',
    );
    expect(bytes58, isNotEmpty);
  });
}
