import '../constants/app_constants.dart';

// ══════════════════════════════════════════════════════
//  KITCHEN DELTA
//
//  What the kitchen still has to be told, worked out by subtracting what it
//  already knows from what the table has ordered.
//
//  The server owns the authoritative version of this — it is what a Kitchen In
//  press actually prints, and it computes it under a lock so two terminals
//  cannot both claim the same lines. This copy exists for one job only:
//  colouring the Kitchen In button without a round trip on every keystroke.
//  It is deliberately the same arithmetic, so the button never says "nothing to
//  send" about a press that would print something.
// ══════════════════════════════════════════════════════

/// Identity of one kitchen line.
///
/// Product id alone is not enough — the same dish with different extras is a
/// different thing to cook. [formattedName] is the name as it is stored and
/// printed, with combo components and chosen modifiers folded in as `>` / `•`
/// sub-lines, so those differences are already inside it. Unit price joins them
/// so a line whose price was overridden is never merged into one at the menu
/// price.
///
/// Must produce the same input string the backend hashes in `itemKeyFor`
/// (orderController.js) — that function SHA-1s exactly this, and the Sub
/// Terminal app builds the same key. A disagreement anywhere here reads as
/// "this line is brand new" and reprints something the kitchen already has.
String kitchenItemKey(
  int? productId,
  String formattedName,
  double price, {
  String? notes,
}) {
  final cleanName = formattedName.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final cleanNotes = (notes ?? '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .trim();
  final base = '${productId ?? 0}|$cleanName|${price.toStringAsFixed(2)}';
  return cleanNotes.isNotEmpty ? '$base|note:$cleanNotes' : base;
}

/// One line of a kitchen ticket: what to cook, or what to cancel.
class KitchenLine {
  final String itemKey;
  final int? productId;
  final int? categoryId;

  /// Name as printed, sub-lines included.
  final String productName;

  /// Optional item-level modification note for the kitchen.
  final String? notes;

  final double price;
  final int quantity;

  const KitchenLine({
    required this.itemKey,
    required this.productId,
    this.categoryId,
    required this.productName,
    this.notes,
    required this.price,
    required this.quantity,
  });

  /// Reads a line out of a `new_items` / `void_items` / `kitchen_sent_items`
  /// array returned by the orders API.
  factory KitchenLine.fromJson(Map<String, dynamic> raw) {
    final productId = raw['product_id'] == null
        ? null
        : AppConstants.parseInt(raw['product_id']);
    final rawCatId = raw['category_id'] == null
        ? null
        : AppConstants.parseInt(raw['category_id']);
    final categoryId = (rawCatId != null && rawCatId > 0) ? rawCatId : null;
    final name = raw['product_name'] as String? ?? 'Product';
    final rawNotes = raw['notes']?.toString().trim();
    final notes = (rawNotes != null && rawNotes.isNotEmpty) ? rawNotes : null;
    final price = AppConstants.parseDouble(raw['price']);

    return KitchenLine(
      // The server's key is a hash of the same fields; it is opaque here
      // and only ever compared, never parsed. Rebuilt locally when a payload
      // predates it so an older server cannot leave lines unkeyed.
      itemKey: raw['item_key'] as String? ??
          kitchenItemKey(productId, name, price, notes: notes),
      productId: productId,
      categoryId: categoryId,
      productName: name,
      notes: notes,
      price: price,
      quantity: AppConstants.parseInt(raw['quantity'], 0),
    );
  }

  KitchenLine copyWithQuantity(int newQuantity) => KitchenLine(
        itemKey: itemKey,
        productId: productId,
        categoryId: categoryId,
        productName: productName,
        notes: notes,
        price: price,
        quantity: newQuantity,
      );
}

/// Everything one Kitchen In press would put on paper.
class KitchenDelta {
  /// Added products and increased quantities — the kitchen has to cook these.
  final List<KitchenLine> newItems;

  /// Reduced quantities and deleted products — the kitchen has to stop.
  final List<KitchenLine> voidItems;

  /// True when the kitchen has never seen this order, which makes [newItems]
  /// the whole order rather than an amendment to one.
  final bool isFirstSend;

  const KitchenDelta({
    this.newItems = const [],
    this.voidItems = const [],
    this.isFirstSend = false,
  });

  static const KitchenDelta empty = KitchenDelta();

  bool get isEmpty => newItems.isEmpty && voidItems.isEmpty;
  bool get isNotEmpty => !isEmpty;

  static List<KitchenLine> _linesFrom(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => KitchenLine.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// Reads the delta out of a `/kitchen-batch` or `/kitchen-pending` response.
  factory KitchenDelta.fromResponse(Map<String, dynamic> body) {
    return KitchenDelta(
      newItems: _linesFrom(body['new_items']),
      voidItems: _linesFrom(body['void_items']),
      isFirstSend: body['first_send'] == true,
    );
  }
}

/// Quantities the kitchen has been told about, keyed by [kitchenItemKey].
///
/// Built from the `kitchen_sent_items` the orders API attaches to an order, so
/// reopening a table on any terminal recovers the same state — the kitchen's
/// memory lives on the server, not in whichever app happened to press the
/// button.
Map<String, int> kitchenSentFromOrder(Map<String, dynamic> order) {
  final raw = order['kitchen_sent_items'];
  if (raw is List && raw.isNotEmpty) {
    final out = <String, int>{};
    for (final entry in raw) {
      if (entry is! Map) continue;
      final line = KitchenLine.fromJson(Map<String, dynamic>.from(entry));
      // Keyed locally rather than by the server's hash: the cart can only build
      // the local form, and this map is only ever read against a cart.
      final key = kitchenItemKey(
        line.productId,
        line.productName,
        line.price,
        notes: line.notes,
      );
      out[key] = (out[key] ?? 0) + line.quantity;
    }
    return out;
  }

  // If kitchen_sent_items is not explicitly provided, but the order is already
  // in KitchenIn or Completed status, all items in this order have already been sent to the kitchen.
  final status = order['order_status']?.toString();
  if (status == 'KitchenIn' || status == 'Completed') {
    final items = order['items'];
    if (items is List && items.isNotEmpty) {
      final out = <String, int>{};
      for (final entry in items) {
        if (entry is! Map) continue;
        final productId = entry['product_id'] == null
            ? null
            : AppConstants.parseInt(entry['product_id']);
        final productName = entry['product_name'] as String? ?? 'Product';
        final rawNotes = entry['notes']?.toString().trim();
        final price = AppConstants.parseDouble(entry['price']);
        final qty = AppConstants.parseInt(entry['quantity'], 0);
        final key = kitchenItemKey(
          productId,
          productName,
          price,
          notes: (rawNotes != null && rawNotes.isNotEmpty) ? rawNotes : null,
        );
        out[key] = (out[key] ?? 0) + qty;
      }
      return out;
    }
  }

  return {};
}

/// Whether a cart holds anything the kitchen has not been told about.
///
/// [currentQuantities] is the cart collapsed by [kitchenItemKey]; [sentQuantities]
/// is what [kitchenSentFromOrder] returned for the same order. A press is worth
/// making when either side holds something the other does not.
bool hasPendingKitchenChanges(
  Map<String, int> currentQuantities,
  Map<String, int> sentQuantities,
) {
  for (final entry in currentQuantities.entries) {
    if (entry.value > (sentQuantities[entry.key] ?? 0)) return true;
  }
  for (final entry in sentQuantities.entries) {
    if (entry.value > (currentQuantities[entry.key] ?? 0)) return true;
  }
  return false;
}
