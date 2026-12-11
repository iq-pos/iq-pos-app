/// Money formatting shared by the cart, the receipt preview and anything else
/// that shows an amount.
///
/// Ported from `formatCurrency` in `src/lib/cart.js`, and kept in one place so
/// the symbol is a single-line change if the deployment currency ever differs.
String formatCurrency(num? amount) =>
    '₹${(amount ?? 0).toDouble().toStringAsFixed(2)}';
