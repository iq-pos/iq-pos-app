import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_frontend/utils/order_pricing.dart';

void main() {
  group('OrderPricing.computeRoundOff Tests', () {
    test('Example 1 from prompt: \$10.23 with Round Down 0.10 -> adjustment -\$0.03, payable \$10.20', () {
      final res = OrderPricing.computeRoundOff(
        amount: 10.23,
        enabled: true,
        type: 'Round Down',
        value: 0.10,
      );
      expect(res.originalAmount, 10.23);
      expect(res.roundOffAmount, -0.03);
      expect(res.payableAmount, 10.20);
    });

    test('Example 2 from prompt: \$10.23 with Round Up 0.05 -> adjustment +\$0.02, payable \$10.25', () {
      final res = OrderPricing.computeRoundOff(
        amount: 10.23,
        enabled: true,
        type: 'Round Up',
        value: 0.05,
      );
      expect(res.originalAmount, 10.23);
      expect(res.roundOffAmount, 0.02);
      expect(res.payableAmount, 10.25);
    });

    test('\$10.23 with Round Up 1.00 -> adjustment +\$0.77, payable \$11.00', () {
      final res = OrderPricing.computeRoundOff(
        amount: 10.23,
        enabled: true,
        type: 'Round Up',
        value: 1.00,
      );
      expect(res.originalAmount, 10.23);
      expect(res.roundOffAmount, 0.77);
      expect(res.payableAmount, 11.00);
    });

    test('\$10.23 with Round Down 1.00 -> adjustment -\$0.23, payable \$10.00', () {
      final res = OrderPricing.computeRoundOff(
        amount: 10.23,
        enabled: true,
        type: 'Round Down',
        value: 1.00,
      );
      expect(res.originalAmount, 10.23);
      expect(res.roundOffAmount, -0.23);
      expect(res.payableAmount, 10.00);
    });

    test('\$10.23 with Round Down 0.05 -> adjustment -\$0.03, payable \$10.20', () {
      final res = OrderPricing.computeRoundOff(
        amount: 10.23,
        enabled: true,
        type: 'Round Down',
        value: 0.05,
      );
      expect(res.originalAmount, 10.23);
      expect(res.roundOffAmount, -0.03);
      expect(res.payableAmount, 10.20);
    });

    test('\$10.23 with Round Up 0.10 -> adjustment +\$0.07, payable \$10.30', () {
      final res = OrderPricing.computeRoundOff(
        amount: 10.23,
        enabled: true,
        type: 'Round Up',
        value: 0.10,
      );
      expect(res.originalAmount, 10.23);
      expect(res.roundOffAmount, 0.07);
      expect(res.payableAmount, 10.30);
    });

    test('Exact multiple: \$10.20 with Round Down 0.10 -> adjustment \$0.00, payable \$10.20', () {
      final res = OrderPricing.computeRoundOff(
        amount: 10.20,
        enabled: true,
        type: 'Round Down',
        value: 0.10,
      );
      expect(res.originalAmount, 10.20);
      expect(res.roundOffAmount, 0.00);
      expect(res.payableAmount, 10.20);
    });

    test('Exact multiple: \$10.20 with Round Up 0.10 -> adjustment \$0.00, payable \$10.20', () {
      final res = OrderPricing.computeRoundOff(
        amount: 10.20,
        enabled: true,
        type: 'Round Up',
        value: 0.10,
      );
      expect(res.originalAmount, 10.20);
      expect(res.roundOffAmount, 0.00);
      expect(res.payableAmount, 10.20);
    });

    test('Disabled round-off preserves original amount without adjustment', () {
      final res = OrderPricing.computeRoundOff(
        amount: 10.23,
        enabled: false,
        type: 'Round Up',
        value: 0.05,
      );
      expect(res.originalAmount, 10.23);
      expect(res.roundOffAmount, 0.00);
      expect(res.payableAmount, 10.23);
    });

    test('Zero or negative amounts return 0 safely', () {
      final res0 = OrderPricing.computeRoundOff(
        amount: 0.0,
        enabled: true,
        type: 'Round Up',
        value: 0.05,
      );
      expect(res0.payableAmount, 0.0);
      expect(res0.roundOffAmount, 0.0);

      final resNeg = OrderPricing.computeRoundOff(
        amount: -5.0,
        enabled: true,
        type: 'Round Up',
        value: 0.05,
      );
      expect(resNeg.payableAmount, 0.0);
      expect(resNeg.roundOffAmount, 0.0);
    });
  });

  group('OrderPricing.computeTotals with Round-Off Integration Tests', () {
    test('computeTotals applies round-off to final grandTotal', () {
      // Subtotal $10.00 + 5% Tax ($0.50) = $10.50
      // Normal discount $0.27 -> taxable subtotal $9.73 -> tax 5% ($0.49) = $10.22
      final pricing = OrderPricing.computeTotals(
        subtotal: 10.00,
        normalDiscountType: 'fixed',
        normalDiscountValue: 0.27,
        taxPercentage: 5.0,
        roundOffEnabled: true,
        roundOffType: 'Round Up',
        roundOffValue: 0.05,
      );

      // 9.73 + 0.49 = 10.22
      // Round Up 0.05 -> 10.25 (diff +0.03)
      expect(pricing.originalAmount, 10.22);
      expect(pricing.roundOffAmount, 0.03);
      expect(pricing.payableAmount, 10.25);
      expect(pricing.grandTotal, 10.25);
      expect(pricing.hasRoundOff, isTrue);
    });
  });
}
