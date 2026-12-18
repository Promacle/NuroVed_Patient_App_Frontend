import 'dart:typed_data';
import 'package:nuroved_patient/core/utils/binary_file_validator.dart';

/// Central reusable validation utility for medical, authentication, and form inputs.
class AppValidators {
  AppValidators._();

  static final RegExp _emailRegex = RegExp(
    r'^[a-zA-Z0-9.!#$%&’*+/=?^_`{|}~-]+@[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+$',
  );

  /// Validates an email address.
  static String? email(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Email address is required';
    }
    final trimmed = value.trim();
    if (!_emailRegex.hasMatch(trimmed) || trimmed.endsWith('.')) {
      return 'Please enter a valid email address';
    }
    return null;
  }

  /// Validates a phone number (E.164 or Indian 10-digit format).
  static String? phone(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Phone number is required';
    }
    final cleaned = value.replaceAll(RegExp(r'[\s\-()]'), '');
    final digitsOnly = cleaned.startsWith('+') ? cleaned.substring(1) : cleaned;

    if (!RegExp(r'^\d+$').hasMatch(digitsOnly)) {
      return 'Phone number must contain only digits';
    }

    // Support standard 10-digit mobile, with optional 91 or 0 prefix
    if (digitsOnly.length == 10) {
      return null;
    }
    if (digitsOnly.length == 11 && digitsOnly.startsWith('0')) {
      return null;
    }
    if (digitsOnly.length == 12 && digitsOnly.startsWith('91')) {
      return null;
    }
    // General international length bounds: 7 to 15 digits
    if (digitsOnly.length >= 7 && digitsOnly.length <= 15) {
      return null;
    }

    return 'Please enter a valid phone number';
  }

  /// Validates a date of birth in DD/MM/YYYY or YYYY-MM-DD format.
  /// Enforces calendar validity, rejects future dates and ages > 125.
  static String? dateOfBirth(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'Date of birth is required';
    }
    final trimmed = value.trim();

    int? day, month, year;

    if (trimmed.contains('/')) {
      final parts = trimmed.split('/');
      if (parts.length != 3) {
        return 'Please enter date in DD/MM/YYYY format';
      }
      day = int.tryParse(parts[0]);
      month = int.tryParse(parts[1]);
      year = int.tryParse(parts[2]);
    } else if (trimmed.contains('-')) {
      final parts = trimmed.split('-');
      if (parts.length != 3) {
        return 'Please enter date in YYYY-MM-DD format';
      }
      year = int.tryParse(parts[0]);
      month = int.tryParse(parts[1]);
      day = int.tryParse(parts[2]);
    } else {
      return 'Please enter a valid date';
    }

    if (day == null || month == null || year == null) {
      return 'Date must contain valid numeric parts';
    }

    if (month < 1 || month > 12) {
      return 'Month must be between 1 and 12';
    }

    if (year < 1800) {
      return 'Please enter a realistic date of birth';
    }

    // Days in month validation
    final daysInMonth = _daysInMonth(year, month);
    if (day < 1 || day > daysInMonth) {
      return 'Day must be between 1 and $daysInMonth for the selected month';
    }

    final parsedDate = DateTime(year, month, day);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    if (parsedDate.isAfter(today)) {
      return 'Date of birth cannot be in the future';
    }

    // Age validation (> 125 years old)
    var age = today.year - parsedDate.year;
    if (today.month < parsedDate.month ||
        (today.month == parsedDate.month && today.day < parsedDate.day)) {
      age--;
    }

    if (age > 125) {
      return 'Please enter a realistic date of birth';
    }

    return null;
  }

  static int _daysInMonth(int year, int month) {
    switch (month) {
      case 2:
        final isLeapYear =
            (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0);
        return isLeapYear ? 29 : 28;
      case 4:
      case 6:
      case 9:
      case 11:
        return 30;
      default:
        return 31;
    }
  }

  /// Validates that a string field is not empty.
  static String? requiredField(
    String? value, [
    String fieldName = 'This field',
  ]) {
    if (value == null || value.trim().isEmpty) {
      return '$fieldName is required';
    }
    return null;
  }

  /// Validates a numeric measurement within realistic biological bounds.
  static String? numericMeasurement(
    String? value, {
    required double min,
    required double max,
    String fieldName = 'Value',
    String? unit,
  }) {
    if (value == null || value.trim().isEmpty) {
      return '$fieldName is required';
    }
    final parsed = double.tryParse(value.trim());
    if (parsed == null) {
      return '$fieldName must be a valid number';
    }
    final unitSuffix = unit != null ? ' $unit' : '';
    if (parsed < min) {
      return '$fieldName cannot be less than $min$unitSuffix';
    }
    if (parsed > max) {
      return '$fieldName cannot exceed $max$unitSuffix';
    }
    return null;
  }

  /// Validates uploaded file type (extension) and size.
  static String? fileTypeAndSize({
    required String fileName,
    required int byteLength,
    required List<String> allowedExtensions,
    required int maxBytes,
  }) {
    if (fileName.trim().isEmpty) {
      return 'File name is required';
    }
    if (fileName.contains('/') ||
        fileName.contains(r'\') ||
        fileName.contains('..') ||
        fileName.contains('\x00')) {
      return 'File name contains invalid path traversal characters';
    }
    final dotIndex = fileName.lastIndexOf('.');
    if (dotIndex == -1 || dotIndex == fileName.length - 1) {
      return 'File has no extension';
    }
    final ext = fileName.substring(dotIndex + 1).toLowerCase();
    final normalizedAllowed = allowedExtensions
        .map((e) => e.toLowerCase())
        .toList();

    if (!normalizedAllowed.contains(ext)) {
      return 'File format .$ext is not allowed. Supported formats: ${allowedExtensions.join(", ")}';
    }

    if (byteLength <= 0) {
      return 'File cannot be empty';
    }

    if (byteLength > maxBytes) {
      final maxMb = (maxBytes / (1024 * 1024)).toStringAsFixed(1);
      return 'File size exceeds maximum allowed limit of ${maxMb}MB';
    }

    return null;
  }

  // Convenient alias methods
  static String? validateFullName(String? value) =>
      requiredField(value, 'Full name');
  static String? validateEmail(String? value) => email(value);
  static String? validatePhone(String? value) => phone(value);
  static String? validateDateOfBirth(String? value) => dateOfBirth(value);
  static String? validateNumericMeasurement(
    String? value, {
    required double min,
    required double max,
    String fieldName = 'Value',
    String? unit,
  }) => numericMeasurement(
    value,
    min: min,
    max: max,
    fieldName: fieldName,
    unit: unit,
  );

  static String? validateFileType(String fileName, List<String> allowed) {
    final dotIndex = fileName.lastIndexOf('.');
    if (dotIndex == -1 || dotIndex == fileName.length - 1) {
      return 'File has no extension';
    }
    final ext = fileName.substring(dotIndex + 1).toLowerCase();
    if (!allowed.map((e) => e.toLowerCase()).contains(ext)) {
      return 'File format .$ext is not allowed. Supported formats: ${allowed.join(", ")}';
    }
    return null;
  }

  static String? validateFileSize(int bytes, int maxBytes) {
    if (bytes <= 0) return 'File cannot be empty';
    if (bytes > maxBytes) {
      final maxMb = (maxBytes / (1024 * 1024)).toStringAsFixed(1);
      return 'File size exceeds maximum allowed limit of ${maxMb}MB';
    }
    return null;
  }

  /// Validates file content signature (magic bytes) against its declared extension.
  static String? validateContentSignature(String fileName, List<int>? bytes) {
    if (bytes == null || bytes.isEmpty) {
      return 'File data cannot be empty';
    }

    final dotIndex = fileName.lastIndexOf('.');
    if (dotIndex == -1 || dotIndex == fileName.length - 1) {
      return 'File has no extension';
    }
    final ext = fileName.substring(dotIndex + 1).toLowerCase();

    switch (ext) {
      case 'pdf':
        if (bytes.length < 4 ||
            bytes[0] != 0x25 ||
            bytes[1] != 0x50 ||
            bytes[2] != 0x44 ||
            bytes[3] != 0x46) {
          return 'Invalid PDF: file content signature does not match PDF format';
        }
        break;
      case 'jpg':
      case 'jpeg':
        if (bytes.length < 3 ||
            bytes[0] != 0xFF ||
            bytes[1] != 0xD8 ||
            bytes[2] != 0xFF) {
          return 'Invalid JPEG: file content signature does not match JPEG format';
        }
        break;
      case 'png':
        if (bytes.length < 8 ||
            bytes[0] != 0x89 ||
            bytes[1] != 0x50 ||
            bytes[2] != 0x4E ||
            bytes[3] != 0x47 ||
            bytes[4] != 0x0D ||
            bytes[5] != 0x0A ||
            bytes[6] != 0x1A ||
            bytes[7] != 0x0A) {
          return 'Invalid PNG: file content signature does not match PNG format';
        }
        break;
      default:
        return 'Unsupported file format .$ext';
    }
    return null;
  }

  /// Full medical document validation checking extension, size limit (10MB), and content signature.
  static String? validateMedicalDocument({
    required String fileName,
    required int byteLength,
    List<int>? bytes,
    int maxBytes = 10485760, // 10MB
  }) {
    final typeAndSizeErr = fileTypeAndSize(
      fileName: fileName,
      byteLength: byteLength,
      allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png'],
      maxBytes: maxBytes,
    );
    if (typeAndSizeErr != null) return typeAndSizeErr;

    if (bytes != null && bytes.isNotEmpty) {
      return validateContentSignature(fileName, bytes);
    }
    return null;
  }

  /// Validates image dimensions against maximum allowed width, height, and total pixel count.
  /// Protects against decompression bombs and excessive memory consumption.
  static String? validateImageDimensions(
    Uint8List? bytes, {
    int maxWidth = BinaryFileValidator.defaultMaxImageWidth,
    int maxHeight = BinaryFileValidator.defaultMaxImageHeight,
    int maxPixels = BinaryFileValidator.defaultMaxImagePixels,
  }) {
    final result = BinaryFileValidator.validateImageDimensions(
      bytes,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      maxPixels: maxPixels,
    );
    return result.isValid ? null : result.errorMessage;
  }

  /// Regular expression for RFC 4122 standard UUID format (36 chars: 8-4-4-4-12 hex).
  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  /// Validates whether [value] is a valid RFC 4122 UUID (case-insensitive, 36 characters with hyphens).
  ///
  /// Rejects null, empty, whitespace-only, malformed, or non-UUID strings.
  static bool isValidUuid(String? value) {
    if (value == null) return false;
    final trimmed = value.trim();
    if (trimmed.length != 36) return false;
    return _uuidRegex.hasMatch(trimmed);
  }

  /// Validates a UUID field, returning an error message if invalid.
  static String? uuid(String? value, [String fieldName = 'Identifier']) {
    if (value == null || value.trim().isEmpty) {
      return '$fieldName is required';
    }
    if (!isValidUuid(value)) {
      return '$fieldName must be a valid UUID';
    }
    return null;
  }

  static String? validateUuid(String? value, [String fieldName = 'Identifier']) =>
      uuid(value, fieldName);

  static final RegExp _bucketNameRegex = RegExp(
    r'^[a-z0-9][a-z0-9._-]{1,61}[a-z0-9]$',
  );

  /// Validates whether [bucket] is a valid Supabase storage bucket name.
  ///
  /// Enforces:
  /// - 3 to 63 characters long.
  /// - Lowercase alphanumeric, dots, hyphens, and underscores.
  /// - Must start and end with an alphanumeric character.
  /// - Rejects consecutive dots ('..'), slashes ('/'), and backslashes ('\').
  static bool isValidStorageBucketName(String? bucket) {
    if (bucket == null) return false;
    final trimmed = bucket.trim();
    if (trimmed != bucket) return false;
    if (trimmed.length < 3 || trimmed.length > 63) return false;
    if (trimmed.contains('..') ||
        trimmed.contains('/') ||
        trimmed.contains(r'\')) {
      return false;
    }
    return _bucketNameRegex.hasMatch(trimmed);
  }

  /// Validates a storage bucket name, returning an error message if invalid.
  static String? validateStorageBucketName(
    String? bucket, [
    String fieldName = 'Bucket name',
  ]) {
    if (bucket == null || bucket.trim().isEmpty) {
      return '$fieldName is required';
    }
    if (!isValidStorageBucketName(bucket)) {
      return '$fieldName must be 3-63 characters, start/end with alphanumeric, and contain only safe characters';
    }
    return null;
  }

  /// Validates whether [path] is a safe and valid Supabase storage object path.
  ///
  /// Enforces strict fail-closed security rules:
  /// - Non-null, non-empty, and non-whitespace.
  /// - No leading slash, trailing slash, or duplicate consecutive slashes (`//`).
  /// - No literal dot segments (`.` or `..`) or dot-only segments.
  /// - No percent-encoded dot segments (`%2e`, `%2E`, etc.) or encoded separators (`%2f`, `%2F`, `%5c`, `%5C`).
  /// - No backslashes (`\`) or URI delimiters (`?`, `#`, `&`).
  /// - No ASCII control characters or null bytes (`\x00-\x1F`, `\x7F`).
  /// - Preserves nested object paths (`owner/subject/record/file.ext`) and filenames with dots.
  static bool isValidStoragePath(String? path) =>
      validateStoragePath(path) == null;

  /// Validates a storage object path, returning an error message if invalid or null if valid.
  static String? validateStoragePath(
    String? path, [
    String fieldName = 'Storage path',
  ]) {
    if (path == null || path.trim().isEmpty) {
      return '$fieldName is required';
    }

    if (path != path.trim()) {
      return '$fieldName contains leading or trailing whitespace';
    }

    // Check for ASCII control characters and null bytes
    if (RegExp(r'[\x00-\x1F\x7F]').hasMatch(path)) {
      return '$fieldName contains invalid control characters';
    }

    // Reject backslashes
    if (path.contains(r'\')) {
      return '$fieldName contains invalid path traversal characters';
    }

    // Reject URI delimiters and parameters
    if (path.contains('?') || path.contains('#') || path.contains('&')) {
      return '$fieldName contains invalid URL control characters';
    }

    // Check for encoded separators or traversal (case-insensitive)
    final lower = path.toLowerCase();
    if (lower.contains('%2f') || lower.contains('%5c')) {
      return '$fieldName contains encoded path separators';
    }
    if (lower.contains('%2e')) {
      return '$fieldName contains encoded path traversal characters';
    }
    // Reject any percent-encoded sequences or bare percent characters
    if (path.contains('%')) {
      return '$fieldName contains invalid percent-encoded sequences';
    }

    // Boundary checks: leading slash, trailing slash, duplicate slashes
    if (path.startsWith('/')) {
      return '$fieldName cannot start with a slash';
    }
    if (path.endsWith('/')) {
      return '$fieldName cannot end with a slash';
    }
    if (path.contains('//')) {
      return '$fieldName cannot contain consecutive slashes';
    }

    // Validate individual path segments
    final segments = path.split('/');
    for (final segment in segments) {
      if (segment.isEmpty) {
        return '$fieldName cannot contain empty path segments';
      }
      if (segment != segment.trim()) {
        return '$fieldName contains whitespace in path segment';
      }
      // Reject '.' and '..' and any dot-only segment
      if (segment == '.' || segment == '..') {
        return '$fieldName contains invalid path traversal characters';
      }
      if (segment.replaceAll('.', '').isEmpty) {
        return '$fieldName contains invalid dot-only segment';
      }
    }

    return null;
  }
}

typedef Validators = AppValidators;
