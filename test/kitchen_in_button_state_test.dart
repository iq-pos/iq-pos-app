import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_frontend/utils/kitchen_delta.dart';

void main() {
  group('Kitchen In Button State and Delta Computation', () {
    test('Order with order_status = KitchenIn and empty kitchen_sent_items is marked as sent', () {
      final order = {
        'id': 101,
        'order_number': 'ORD-101',
        'order_status': 'KitchenIn',
        'kitchen_sent_items': [],
        'items': [
          {
            'product_id': 5,
            'product_name': 'Chicken Burger',
            'price': 150.0,
            'quantity': 2,
          },
          {
            'product_id': 6,
            'product_name': 'French Fries',
            'price': 80.0,
            'quantity': 1,
          },
        ],
      };

      final sentMap = kitchenSentFromOrder(order);

      // Verify that both items are marked in sentMap
      final burgerKey = kitchenItemKey(5, 'Chicken Burger', 150.0);
      final friesKey = kitchenItemKey(6, 'French Fries', 80.0);

      expect(sentMap[burgerKey], equals(2));
      expect(sentMap[friesKey], equals(1));

      // Simulate cart with the exact same items
      final currentCartQuantities = {
        burgerKey: 2,
        friesKey: 1,
      };

      // Since items match sent quantities, hasPendingKitchenChanges must be FALSE (Grey / Completed button)
      final hasPending = hasPendingKitchenChanges(currentCartQuantities, sentMap);
      expect(hasPending, isFalse);
    });

    test('Adding a new item to an existing KitchenIn order triggers pending kitchen work (Orange button)', () {
      final order = {
        'id': 102,
        'order_number': 'ORD-102',
        'order_status': 'KitchenIn',
        'kitchen_sent_items': [],
        'items': [
          {
            'product_id': 5,
            'product_name': 'Chicken Burger',
            'price': 150.0,
            'quantity': 2,
          },
        ],
      };

      final sentMap = kitchenSentFromOrder(order);
      final burgerKey = kitchenItemKey(5, 'Chicken Burger', 150.0);
      final cokeKey = kitchenItemKey(7, 'Coke', 40.0);

      // Cart now has an extra Coke added
      final currentCartQuantities = {
        burgerKey: 2,
        cokeKey: 1,
      };

      final hasPending = hasPendingKitchenChanges(currentCartQuantities, sentMap);
      expect(hasPending, isTrue);
    });

    test('Increasing quantity of an item in KitchenIn order triggers pending work', () {
      final order = {
        'id': 103,
        'order_number': 'ORD-103',
        'order_status': 'KitchenIn',
        'kitchen_sent_items': [],
        'items': [
          {
            'product_id': 5,
            'product_name': 'Chicken Burger',
            'price': 150.0,
            'quantity': 2,
          },
        ],
      };

      final sentMap = kitchenSentFromOrder(order);
      final burgerKey = kitchenItemKey(5, 'Chicken Burger', 150.0);

      // Cart now has quantity 3 instead of 2
      final currentCartQuantities = {
        burgerKey: 3,
      };

      final hasPending = hasPendingKitchenChanges(currentCartQuantities, sentMap);
      expect(hasPending, isTrue);
    });

    test('Explicit kitchen_sent_items takes precedence when present', () {
      final order = {
        'id': 104,
        'order_number': 'ORD-104',
        'order_status': 'KitchenIn',
        'kitchen_sent_items': [
          {
            'item_key': '5|Chicken Burger|150.00',
            'product_id': 5,
            'product_name': 'Chicken Burger',
            'price': 150.0,
            'quantity': 1,
          },
        ],
        'items': [
          {
            'product_id': 5,
            'product_name': 'Chicken Burger',
            'price': 150.0,
            'quantity': 2,
          },
        ],
      };

      final sentMap = kitchenSentFromOrder(order);
      final burgerKey = kitchenItemKey(5, 'Chicken Burger', 150.0);

      // Since kitchen_sent_items explicitly recorded 1, sentMap is 1
      expect(sentMap[burgerKey], equals(1));

      // Cart has 2, so 1 is still pending
      final currentCartQuantities = {
        burgerKey: 2,
      };

      final hasPending = hasPendingKitchenChanges(currentCartQuantities, sentMap);
      expect(hasPending, isTrue);
    });
  });
}
