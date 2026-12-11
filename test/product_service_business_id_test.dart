import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/product_lookup_service.dart';
import 'package:flutter_frontend/services/product_service.dart';

void main() {
  group('Product Fetching API - Frontend dynamic business_id tests', () {
    test('getProducts sends business_id in query parameter and X-Business-Id header', () async {
      Uri? capturedUri;
      Map<String, String>? capturedHeaders;

      final mockClient = MockClient((request) async {
        capturedUri = request.url;
        capturedHeaders = request.headers;
        return http.Response(
          jsonEncode({
            'success': true,
            'business_id': 'biz_dynamic_999',
            'products': [],
            'pagination': {'total': 0, 'page': 1, 'totalPages': 1},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      ProductService.instance.client = mockClient;

      final result = await ProductService.instance.getProducts(
        businessId: 'biz_dynamic_999',
      );

      expect(result['success'], isTrue);
      expect(capturedUri, isNotNull);
      expect(capturedUri!.queryParameters['business_id'], equals('biz_dynamic_999'));
      expect(capturedHeaders!['X-Business-Id'], equals('biz_dynamic_999'));
    });

    test('ProductRepository sync passes businessId down to ProductService getProducts', () async {
      final requestedBusinessIds = <String?>[];

      final mockClient = MockClient((request) async {
        if (request.url.path.contains('/api/categories')) {
          return http.Response(
            jsonEncode({'success': true, 'categories': []}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.contains('/api/products/sync-ack')) {
          return http.Response(
            jsonEncode({'success': true}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        requestedBusinessIds.add(request.url.queryParameters['business_id']);
        return http.Response(
          jsonEncode({
            'success': true,
            'business_id': request.url.queryParameters['business_id'],
            'products': [],
            'pagination': {'total': 0, 'page': 1, 'totalPages': 1},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      ProductService.instance.client = mockClient;
      CategoryService.instance.client = mockClient;
      ProductRepository.instance.cache = InMemoryProductCache();

      await ProductRepository.instance.sync(businessId: 'biz_repo_test_777');

      expect(requestedBusinessIds, contains('biz_repo_test_777'));
    });

    test('ProductLookupService findByBarcode passes business_id in query and headers', () async {
      Uri? capturedUri;
      Map<String, String>? capturedHeaders;

      final mockClient = MockClient((request) async {
        capturedUri = request.url;
        capturedHeaders = request.headers;
        return http.Response(
          jsonEncode({
            'success': true,
            'found': true,
            'product': {
              'id': 1,
              'name': 'Test Item',
              'price': 10.0,
              'sku': 'BC123',
              'business_id': 'biz_lookup_555',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      ProductLookupService.instance.client = mockClient;
      ProductLookupService.instance.resolveBusinessId = () async => 'biz_lookup_555';
      ProductLookupService.instance.clearCache();

      final result = await ProductLookupService.instance.findByBarcode('BC123');

      expect(result.isFound, isTrue);
      expect(capturedUri, isNotNull);
      expect(capturedUri!.queryParameters['business_id'], equals('biz_lookup_555'));
      expect(capturedHeaders!['X-Business-Id'], equals('biz_lookup_555'));
    });
  });
}
