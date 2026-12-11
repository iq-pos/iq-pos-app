import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flutter_frontend/services/upload_service.dart';
import 'package:flutter_frontend/utils/api_error_helper.dart';
import 'package:flutter_frontend/widgets/image_upload_field.dart';

/// Multipart requests only reach a MockClient's handler as a finalized
/// http.Request, which is all these assertions need.
http.Client _client(http.Response Function(http.BaseRequest) respond) {
  return MockClient.streaming((request, _) async {
    final response = respond(request);
    return http.StreamedResponse(
      Stream.value(utf8.encode(response.body)),
      response.statusCode,
      headers: response.headers,
    );
  });
}

/// Real headers, because the service now reads the format from the bytes and
/// refuses anything it cannot identify — arbitrary filler never reaches the
/// network.
const _png = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D];
const _jpeg = <int>[0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10, 0x4A, 0x46];
const _gif = <int>[0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 1, 0];
const _webp = <int>[
  0x52, 0x49, 0x46, 0x46, 0x1A, 0, 0, 0, 0x57, 0x45, 0x42, 0x50,
];

void main() {
  group('UploadService.sniffImageType', () {
    // Regression: the multipart part used to go out untyped, which http labels
    // application/octet-stream. The backend's image filter rejected that, so
    // every product and printer image upload failed with a 400.
    test('identifies each format the backend accepts', () {
      expect(UploadService.sniffImageType(_png)?.mimeType, 'image/png');
      expect(UploadService.sniffImageType(_jpeg)?.mimeType, 'image/jpeg');
      expect(UploadService.sniffImageType(_gif)?.mimeType, 'image/gif');
      expect(UploadService.sniffImageType(_webp)?.mimeType, 'image/webp');
    });

    test('refuses bytes that are not one of those formats', () {
      expect(UploadService.sniffImageType(<int>[0x25, 0x50, 0x44, 0x46]), isNull);
      expect(UploadService.sniffImageType(<int>[]), isNull);
      // A truncated signature must not count as a match.
      expect(UploadService.sniffImageType(<int>[0x89, 0x50]), isNull);
      // RIFF alone is not WEBP — it is also WAV and AVI.
      expect(
        UploadService.sniffImageType(<int>[0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0]),
        isNull,
      );
    });

    test('reads the real format, not the file extension', () async {
      late http.BaseRequest seen;
      UploadService.instance.client = _client((request) {
        seen = request;
        return http.Response(
          jsonEncode({
            'success': true,
            'imageUrl': 'http://localhost:5000/uploads/product-9.png',
            'filename': 'product-9.png',
          }),
          200,
        );
      });

      // PNG bytes carrying a .jpg name still have to be declared image/png.
      final result = await UploadService.instance.uploadBytes(_png, 'photo.jpg');

      expect(result.isSuccess, isTrue);
      expect(
        (seen as http.MultipartRequest).files.single.contentType.mimeType,
        'image/png',
      );
    });

    test('a non-image never reaches the network', () async {
      var called = false;
      UploadService.instance.client = _client((_) {
        called = true;
        return http.Response('{}', 200);
      });

      final result = await UploadService.instance
          .uploadBytes(<int>[0x25, 0x50, 0x44, 0x46], 'invoice.pdf');

      expect(result.isSuccess, isFalse);
      expect(result.error, contains('not a PNG'));
      expect(called, isFalse);
    });
  });

  group('UploadService.uploadBytes', () {
    test('returns the stored URL the backend generated', () async {
      late Uri seenUri;
      UploadService.instance.client = _client((request) {
        seenUri = request.url;
        return http.Response(
          jsonEncode({
            'success': true,
            'imageUrl': 'http://localhost:5000/uploads/product-123-456.png',
            'path': '/uploads/product-123-456.png',
            'filename': 'product-123-456.png',
          }),
          200,
        );
      });

      final result = await UploadService.instance.uploadBytes(_png, 'burger.png');

      expect(result.isSuccess, isTrue);
      expect(result.imageUrl, 'http://localhost:5000/uploads/product-123-456.png');
      // The unique name comes from the server, never from the picked file.
      expect(result.filename, 'product-123-456.png');
      expect(result.originalName, 'burger.png');
      expect(seenUri.path, '/api/upload');
    });

    test('surfaces a rejection message from the backend', () async {
      UploadService.instance.client = _client(
        (_) => http.Response(
          jsonEncode({
            'success': false,
            'message': 'Only PNG, JPG, WEBP and GIF images are supported.',
          }),
          200,
        ),
      );

      final result = await UploadService.instance.uploadBytes(_gif, 'notes.gif');

      expect(result.isSuccess, isFalse);
      expect(result.error, contains('Only PNG'));
    });

    test('reports a non-200 as a failure rather than throwing', () async {
      UploadService.instance.client = _client((_) => http.Response('boom', 500));

      final result = await UploadService.instance.uploadBytes(_jpeg, 'x.jpg');

      expect(result.isSuccess, isFalse);
      expect(result.error, ApiErrorHelper.standardErrorMessage);
    });
  });

  group('ImageUploadField', () {
    Future<void> pump(WidgetTester tester, String? url, ValueChanged<String?> onChanged) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ImageUploadField(imageUrl: url, onChanged: onChanged),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('offers a file chooser and no URL text field', (tester) async {
      await pump(tester, null, (_) {});

      expect(find.text('Choose Image'), findsOneWidget);
      expect(find.text('No image selected'), findsOneWidget);
      // The point of the change: there is nowhere to paste a link.
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(TextFormField), findsNothing);
    });

    testWidgets('an existing image can be replaced or removed', (tester) async {
      String? changedTo = 'unset';
      await pump(
        tester,
        'http://localhost:5000/uploads/product-1.png',
        (url) => changedTo = url,
      );

      expect(find.text('Replace Image'), findsOneWidget);
      expect(find.text('Remove'), findsOneWidget);

      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();

      expect(changedTo, isNull);
    });
  });
}
