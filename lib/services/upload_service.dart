import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import '../constants/app_constants.dart';
import '../utils/api_error_helper.dart';
import 'auth_service.dart';

/// Result of picking and uploading a product image.
class UploadResult {
  /// URL the backend serves the stored file from — this is what goes in the DB.
  final String? imageUrl;

  /// Unique file name the backend generated for the stored file.
  final String? filename;

  /// Original name of the file the user picked, for display only.
  final String? originalName;

  final String? error;

  /// True when the user dismissed the file picker without choosing anything.
  final bool cancelled;

  const UploadResult._({
    this.imageUrl,
    this.filename,
    this.originalName,
    this.error,
    this.cancelled = false,
  });

  const UploadResult.cancelled() : this._(cancelled: true);
  const UploadResult.failure(String message) : this._(error: message);

  const UploadResult.success({
    required String url,
    String? filename,
    String? originalName,
  }) : this._(imageUrl: url, filename: filename, originalName: originalName);

  bool get isSuccess => imageUrl != null;
}

/// Uploads product images picked from the device to the backend's file store.
///
/// The backend writes the bytes under a generated unique name and returns the
/// URL it serves them from; only that URL is ever persisted, so nothing here
/// depends on the user pasting a link.
class UploadService {
  UploadService._();
  static final UploadService instance = UploadService._();

  static const List<String> allowedExtensions = ['png', 'jpg', 'jpeg', 'webp', 'gif'];

  /// Hard cap mirroring the backend's multer limit, so oversized files are
  /// rejected before they are sent over the wire.
  static const int maxBytes = 5 * 1024 * 1024;

  /// Overridable for tests; defaults to a plain client.
  http.Client client = http.Client();

  /// Opens the system file picker and uploads the chosen image.
  Future<UploadResult> pickAndUploadImage() async {
    FilePickerResult? picked;
    try {
      picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: allowedExtensions,
        allowMultiple: false,
        // Required so the bytes are available on web and desktop alike.
        withData: true,
      );
    } catch (_) {
      return const UploadResult.failure('Could not open the file picker.');
    }

    if (picked == null || picked.files.isEmpty) {
      return const UploadResult.cancelled();
    }

    final file = picked.files.first;
    final bytes = file.bytes;

    if (bytes == null || bytes.isEmpty) {
      return const UploadResult.failure('That file could not be read. Please pick another image.');
    }

    if (bytes.length > maxBytes) {
      return const UploadResult.failure('Image is larger than 5 MB. Please pick a smaller file.');
    }

    return uploadBytes(bytes, file.name);
  }

  /// The image type of [bytes], or null when it is not one the backend takes.
  ///
  /// Read from the file's magic number rather than its extension: the backend
  /// filters on the declared MIME type, so declaring one we have not verified
  /// would just move the rejection to the server. A `.jpg` that is really a PNG
  /// still uploads correctly this way.
  static MediaType? sniffImageType(List<int> bytes) {
    bool startsWith(List<int> signature, [int offset = 0]) {
      if (bytes.length < offset + signature.length) return false;
      for (var i = 0; i < signature.length; i++) {
        if (bytes[offset + i] != signature[i]) return false;
      }
      return true;
    }

    if (startsWith([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
      return MediaType('image', 'png');
    }
    if (startsWith([0xFF, 0xD8, 0xFF])) {
      return MediaType('image', 'jpeg');
    }
    if (startsWith([0x47, 0x49, 0x46, 0x38])) {
      return MediaType('image', 'gif');
    }
    // "RIFF" .... "WEBP"
    if (startsWith([0x52, 0x49, 0x46, 0x46]) &&
        startsWith([0x57, 0x45, 0x42, 0x50], 8)) {
      return MediaType('image', 'webp');
    }
    return null;
  }

  /// Uploads raw image [bytes] under [filename].
  ///
  /// Split out from the picker so it can be driven directly in tests and by
  /// any caller that already holds the bytes.
  Future<UploadResult> uploadBytes(List<int> bytes, String filename) async {
    // Without an explicit type, http labels the part application/octet-stream,
    // which the backend's image filter rejects with a 400 — so every upload
    // failed regardless of the file picked.
    final mediaType = sniffImageType(bytes);
    if (mediaType == null) {
      return const UploadResult.failure(
        'That file is not a PNG, JPG, WEBP or GIF image.',
      );
    }

    try {
      final bizId = await AuthService.instance.getBusinessId();
      final authHeaders = await AuthService.instance.getAuthHeaders();
      final uri = Uri.parse('${AppConstants.baseUrl}/api/upload');
      final request = http.MultipartRequest('POST', uri)
        ..headers.addAll(authHeaders)
        ..files.add(http.MultipartFile.fromBytes(
          'image',
          bytes,
          filename: filename,
          contentType: mediaType,
        ));
      if (bizId != null && bizId.isNotEmpty) {
        request.fields['business_id'] = bizId;
      }

      final streamed = await client.send(request).timeout(const Duration(seconds: 30));
      final response = await http.Response.fromStream(streamed);

      final body = ApiErrorHelper.fromHttpResponse(response);
      if (response.statusCode != 200 ||
          body['success'] != true ||
          (body['imageUrl'] == null && body['path'] == null)) {
        return UploadResult.failure(
          body['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
        );
      }

      final url = (body['imageUrl'] as String?) ?? (body['path'] as String);
      return UploadResult.success(
        url: url,
        filename: body['filename'] as String?,
        originalName: filename,
      );
    } catch (e) {
      final errMap = ApiErrorHelper.fromException(e);
      return UploadResult.failure(
        errMap['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
      );
    }
  }
}
