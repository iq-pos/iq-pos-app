import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/product_cache_sqlite.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/modifier_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/utils/cart_signature.dart';

ProductModel _product({
  required int id,
  required String name,
  required double price,
  String productType = 'normal',
  List<ModifierSetModel> modifierSets = const [],
  List<ProductModel> comboItems = const [],
}) {
  return ProductModel(
    id: id,
    name: name,
    sku: 'SKU-$id',
    price: price,
    categoryId: 1,
    categoryName: 'Mains',
    productType: productType,
    status: 'Active',
    modifierSets: modifierSets,
    comboItems: comboItems,
  );
}

void main() {
  late Directory dbDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dbDir = Directory.systemTemp.createTempSync('mod_unlink_test_');
    SqliteProductCache.directoryOverride = dbDir.path;
    ProductRepository.instance.cache = SqliteProductCache();
    ProductCatalog.instance.resolveBusinessId = () async => '100';
    await ProductCatalog.instance.resetForTests();
  });

  tearDown(() async {
    await ProductCatalog.instance.resetForTests();
    SqliteProductCache.directoryOverride = null;
    try {
      dbDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('reconcileCartItemWithCatalog', () {
    test('replaces stale product when modifierSets change with same name/price', () {
      const oldSet = ModifierSetModel(
        id: 201,
        businessId: '100',
        name: 'Required Sauce',
        minSelection: 1,
        maxSelection: 1,
        status: 'Active',
        productIds: [10],
        modifierIds: [301],
        inlineModifiers: [
          ModifierModel(
            id: 301,
            businessId: '100',
            name: 'Spicy Mayo',
            price: 1.5,
            status: 'Active',
          ),
        ],
      );
      final staleInCart = _product(
        id: 10,
        name: 'Burger',
        price: 10.0,
        modifierSets: const [oldSet],
      );
      final latestInCatalog = _product(
        id: 10,
        name: 'Burger',
        price: 10.0,
        modifierSets: const [],
      );

      final res = reconcileCartItemWithCatalog(
        product: staleInCart,
        modifierEntries: const [],
        comboSelections: const [],
        legacyModifiers: const [],
        currentCustomPrice: 10.0,
        allModifiers: const [],
        allModifierSets: const [],
        productLookup: (id) => id == 10 ? latestInCatalog : null,
      );

      expect(res.changed, isTrue);
      expect(res.product.modifierSets, isEmpty);
    });

    test('drops selected modifier when set is still active for another product only', () {
      final burger = _product(id: 10, name: 'Burger', price: 10.0);
      const unlinkedSet = ModifierSetModel(
        id: 201,
        businessId: '100',
        name: 'Add-ons',
        minSelection: 1,
        maxSelection: 2,
        status: 'Active',
        productIds: [20], // unlinked from 10, still linked to 20
        modifierIds: [301],
      );
      const cheese = ModifierModel(
        id: 301,
        businessId: '100',
        name: 'Cheese',
        price: 2.0,
        status: 'Active',
      );

      final res = reconcileCartItemWithCatalog(
        product: burger,
        modifierEntries: const [
          SelectedModifierEntry(
            modifierSetId: 201,
            modifierSetName: 'Add-ons',
            modifierId: 301,
            modifierName: 'Cheese',
            unitPrice: 2.0,
            quantity: 1,
          ),
        ],
        comboSelections: const [],
        legacyModifiers: const [],
        currentCustomPrice: 12.0,
        allModifiers: const [cheese],
        allModifierSets: const [unlinkedSet],
        productLookup: (id) => id == 10 ? burger : null,
      );

      expect(res.changed, isTrue);
      expect(res.modifierEntries, isEmpty);
      expect(res.customPrice, 10.0);
    });

    test('drops modifier from deleted last modifier set and keeps valid combo child modifier', () {
      final childBurger = _product(id: 10, name: 'Burger', price: 8.0);
      final combo = _product(
        id: 50,
        name: 'Meal',
        price: 12.0,
        productType: 'combo',
        comboItems: [childBurger],
      );
      const childSet = ModifierSetModel(
        id: 201,
        businessId: '100',
        name: 'Cheese Choice',
        minSelection: 1,
        maxSelection: 1,
        status: 'Active',
        productIds: [10], // linked to included product, NOT combo id 50
        modifierIds: [301],
      );
      const cheese = ModifierModel(
        id: 301,
        businessId: '100',
        name: 'Cheddar',
        price: 1.5,
        status: 'Active',
      );

      final comboRes = reconcileCartItemWithCatalog(
        product: combo,
        modifierEntries: const [],
        comboSelections: [
          SelectedComboItemConfig(
            includedProduct: childBurger,
            selectedModifiers: const [
              SelectedModifierEntry(
                modifierSetId: 201,
                modifierSetName: 'Cheese Choice',
                modifierId: 301,
                modifierName: 'Cheddar',
                unitPrice: 1.5,
                quantity: 1,
                includedProductId: 10,
              ),
            ],
          ),
        ],
        legacyModifiers: const [],
        currentCustomPrice: 13.5,
        allModifiers: const [cheese],
        allModifierSets: const [childSet],
        productLookup: (id) => id == 50 ? combo : (id == 10 ? childBurger : null),
      );
      expect(comboRes.comboSelections.single.selectedModifiers.length, 1);
      expect(comboRes.customPrice, 13.5);

      final deletedLastSetRes = reconcileCartItemWithCatalog(
        product: childBurger,
        modifierEntries: const [
          SelectedModifierEntry(
            modifierSetId: 201,
            modifierSetName: 'Cheese Choice',
            modifierId: 301,
            modifierName: 'Cheddar',
            unitPrice: 1.5,
            quantity: 1,
          ),
        ],
        comboSelections: const [],
        legacyModifiers: const [],
        currentCustomPrice: 9.5,
        allModifiers: const [],
        allModifierSets: const [],
        productLookup: (id) => id == 10 ? childBurger : null,
      );
      expect(deletedLastSetRes.changed, isTrue);
      expect(deletedLastSetRes.modifierEntries, isEmpty);
      expect(deletedLastSetRes.customPrice, 8.0);
    });
  });

  group('ProductCatalog modifier unlink behavior', () {
    test('removeModifierSet keeps catalog authoritative so stale inline sets do not resurrect', () async {
      const m1 = ModifierModel(id: 301, businessId: '100', name: 'Sauce', price: 1.0);
      const set1 = ModifierSetModel(
        id: 201,
        businessId: '100',
        name: 'Required Sauce',
        minSelection: 1,
        maxSelection: 1,
        status: 'Active',
        productIds: [10],
        modifierIds: [301],
        inlineModifiers: [m1],
      );
      final staleCartProduct = _product(
        id: 10,
        name: 'Burger',
        price: 10.0,
        modifierSets: const [set1],
      );

      await ProductRepository.instance.cache.replaceCatalog(
        businessId: '100',
        products: [_product(id: 10, name: 'Burger', price: 10.0)],
        categories: [CategoryModel(id: 1, name: 'Mains')],
        modifiers: const [m1],
        modifierSets: const [set1],
        syncedAt: DateTime.utc(2027, 1, 2),
      );
      await ProductCatalog.instance.ensureLoaded();
      expect(ProductCatalog.instance.getModifierSetsForProduct(staleCartProduct), hasLength(1));

      await ProductCatalog.instance.removeModifier(301);
      await ProductCatalog.instance.removeModifierSet(201);

      expect(ProductCatalog.instance.modifiers, isEmpty);
      expect(ProductCatalog.instance.modifierSets, isEmpty);
      // Must NOT fall back to staleCartProduct.modifierSets
      expect(ProductCatalog.instance.getModifierSetsForProduct(staleCartProduct), isEmpty);
    });

    test('saveProduct unlinks missing sets only when authoritativeModifierSets is true', () async {
      const m1 = ModifierModel(id: 301, businessId: '100', name: 'Cheese', price: 2.0);
      const set1 = ModifierSetModel(
        id: 201,
        businessId: '100',
        name: 'Extras',
        minSelection: 1,
        maxSelection: 2,
        status: 'Active',
        productIds: [10, 20],
        modifierIds: [301],
        inlineModifiers: [m1],
      );

      await ProductRepository.instance.cache.replaceCatalog(
        businessId: '100',
        products: [
          _product(id: 10, name: 'Burger', price: 10.0),
          _product(id: 20, name: 'Wrap', price: 8.0),
        ],
        categories: [CategoryModel(id: 1, name: 'Mains')],
        modifiers: const [m1],
        modifierSets: const [set1],
        syncedAt: DateTime.utc(2027, 1, 2),
      );
      await ProductCatalog.instance.ensureLoaded();

      // Non-authoritative save (e.g., partial payload omitting modifier_sets) keeps links
      await ProductCatalog.instance.saveProduct(
        _product(id: 10, name: 'Burger', price: 11.0),
        authoritativeModifierSets: false,
      );
      expect(
        ProductCatalog.instance.getModifierSetsForProduct(_product(id: 10, name: 'Burger', price: 11.0)),
        hasLength(1),
      );

      // Authoritative save with empty modifierSets unlinks product 10 while leaving product 20 linked
      await ProductCatalog.instance.saveProduct(
        _product(id: 10, name: 'Burger', price: 11.0, modifierSets: const []),
        authoritativeModifierSets: true,
      );
      expect(
        ProductCatalog.instance.getModifierSetsForProduct(_product(id: 10, name: 'Burger', price: 11.0)),
        isEmpty,
      );
      expect(
        ProductCatalog.instance.getModifierSetsForProduct(_product(id: 20, name: 'Wrap', price: 8.0)),
        hasLength(1),
      );

      final cachedAfter = await ProductRepository.instance.cache.read('100');
      expect(cachedAfter.modifierSets.single.productIds, [20]);
    });
  });
}
