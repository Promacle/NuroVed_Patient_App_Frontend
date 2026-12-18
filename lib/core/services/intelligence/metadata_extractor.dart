import '../../utils/date_parser.dart';
import 'document_analysis_result.dart';

/// Rule-based factual metadata extractor for medical documents.
///
/// Discovers titles, dates, doctors, healthcare facilities, and patient names
/// without fabricating any missing details or generating clinical interpretations.
class MetadataExtractor {
  MetadataExtractor._();

  static const List<String> _facilityKeywords = [
    'hospital',
    'clinic',
    'diagnostic centre',
    'diagnostics',
    'laboratory',
    'pathology',
    'medical centre',
    'healthcare',
    'dispensary',
    'nursing home',
    'health city',
    'speciality hospital',
  ];

  /// Extracts factual metadata from [text] guided by [classification].
  static ExtractedMetadata extract({
    required String text,
    required DocumentClassification classification,
    String? selectedProfileName,
  }) {
    if (text.trim().isEmpty) {
      return ExtractedMetadata.empty();
    }

    final lines = text.split('\n');

    final dateResult = _extractDocumentDate(text, lines);
    final doctor = _extractDoctorName(text, lines);
    final provider = _extractProviderName(lines);
    final patientName = _extractPatientName(text, lines);

    final title = _generateTitle(
      provider: provider,
      classification: classification,
      lines: lines,
    );

    final description = _generateNeutralDescription(
      provider: provider,
      doctor: doctor,
      classification: classification,
    );

    int signals = 0;
    if (title != null) signals++;
    if (dateResult.date != null) signals++;
    if (provider != null) signals++;
    if (doctor != null) signals++;

    ConfidenceLevel confidence;
    if (signals >= 3) {
      confidence = ConfidenceLevel.high;
    } else if (signals >= 2) {
      confidence = ConfidenceLevel.medium;
    } else if (signals == 1) {
      confidence = ConfidenceLevel.low;
    } else {
      confidence = ConfidenceLevel.unknown;
    }

    return ExtractedMetadata(
      suggestedTitle: title,
      documentDate: dateResult.date,
      formattedDate: dateResult.formatted,
      providerName: provider,
      doctorName: doctor,
      detectedPatientName: patientName,
      shortDescription: description,
      confidence: confidence,
    );
  }

  static ({DateTime? date, String? formatted}) _extractDocumentDate(
    String text,
    List<String> lines,
  ) {
    // 1. Strict semantic date extraction with provenance
    final semanticDates = DateParser.extractSemanticDates(text);
    if (semanticDates.isNotEmpty) {
      final valid = semanticDates.firstWhere(
        (d) => d.isValid,
        orElse: () => semanticDates.first,
      );
      if (valid.isValid && valid.date != null) {
        final parsed = valid.date!;
        final formatted =
            '${parsed.day.toString().padLeft(2, '0')}/${parsed.month.toString().padLeft(2, '0')}/${parsed.year}';
        return (date: parsed, formatted: formatted);
      }
    }

    // 2. Strict labeled date matching without guessing standalone numbers
    final contextualRegex = RegExp(
      r'(?:report\s*date|visit\s*date|invoice\s*date|test\s*date|consultation\s*date|date\s*of\s*issue|dated|date)[\s:]+([0-9]{4}[\/\-\.][0-9]{1,2}[\/\-\.][0-9]{1,2}|[0-9]{1,2}[\/\-\.][0-9]{1,2}[\/\-\.][0-9]{2,4}|[0-9]{1,2}\s+[A-Za-z]+\s+[0-9]{4}|[A-Za-z]+\s+[0-9]{1,2},?\s+[0-9]{4})',
      caseSensitive: false,
    );

    final match = contextualRegex.firstMatch(text);
    if (match != null) {
      final rawDateStr = match.group(1)?.trim();
      if (rawDateStr != null) {
        final parsedResult = DateParser.parseContextual(
          rawDateStr,
          surroundingText: text,
        );
        if (parsedResult.hasValidDate &&
            DateParser.isValidMedicalDate(parsedResult.date!)) {
          final parsed = parsedResult.date!;
          final formatted =
              '${parsed.day.toString().padLeft(2, '0')}/${parsed.month.toString().padLeft(2, '0')}/${parsed.year}';
          return (date: parsed, formatted: formatted);
        }
      }
    }

    // Never guess from unlabelled standalone numbers
    return (date: null, formatted: null);
  }

  static String? _extractDoctorName(String text, List<String> lines) {
    // 1. Explicit doctor label (e.g. "Doctor: Dr. Ramesh Mehta" or "Consultant: Dr. Priya Patel")
    final labeledRegex = RegExp(
      r'(?:doctor|consultant|physician|prescribed\s*by|treating\s*doctor)[\s:]+(?:Dr\.?\s*)?([A-Z][a-zA-Z\.\s]+?)(?=\n|\r|,|;|\(|$)',
      caseSensitive: false,
    );
    final match = labeledRegex.firstMatch(text);
    if (match != null) {
      final name = match.group(1)?.trim();
      if (name != null &&
          name.length >= 3 &&
          !name.toLowerCase().contains('hospital')) {
        return name.startsWith('Dr.') ? name : 'Dr. $name';
      }
    }

    // 2. Line scan for Dr. <First> <Last>
    final drRegex = RegExp(
      r'\b(Dr\.?\s+[A-Z][a-zA-Z\.]*(?:\s+[A-Z][a-zA-Z\.]+)+)\b',
    );
    for (final line in lines) {
      final drMatch = drRegex.firstMatch(line);
      if (drMatch != null) {
        return drMatch.group(1)!.trim();
      }
    }

    return null;
  }

  static String? _extractProviderName(List<String> lines) {
    // Healthcare facility names usually appear in the top 10 lines of the header
    final headerLines = lines.take(12);

    for (final line in headerLines) {
      final trimmed = line.trim();
      final lower = trimmed.toLowerCase();

      for (final kw in _facilityKeywords) {
        if (lower.contains(kw) &&
            trimmed.length <= 60 &&
            !lower.contains('patient')) {
          // Clean common prefix artifacts
          var cleanName = trimmed
              .replaceAll(RegExp(r'^[\#\*\-\s]+'), '')
              .trim();
          return cleanName;
        }
      }
    }

    return null;
  }

  static String? _extractPatientName(String text, List<String> lines) {
    final patientRegex = RegExp(
      r'(?:patient\s*name|pt\.?\s*name|name\s*of\s*patient|patient)[\s:]+([A-Za-z\s\.]+?)(?=\s+(?:age|sex|gender|date|dr|mr|mrs|ms|id|uhid|ref)|\n|\r|$)',
      caseSensitive: false,
    );

    final match = patientRegex.firstMatch(text);
    if (match != null) {
      final raw = match.group(1)?.trim();
      if (raw != null &&
          raw.length >= 3 &&
          !raw.toLowerCase().contains('hospital')) {
        return raw;
      }
    }

    return null;
  }

  static String? _generateTitle({
    required String? provider,
    required DocumentClassification classification,
    required List<String> lines,
  }) {
    // 1. Look for explicit title phrases in top lines (e.g. "Complete Blood Count", "Discharge Summary")
    for (final line in lines.take(8)) {
      final lower = line.toLowerCase();
      if (lower.contains('report') ||
          lower.contains('prescription') ||
          lower.contains('summary') ||
          lower.contains('invoice') ||
          lower.contains('certificate')) {
        final clean = line.replaceAll(RegExp(r'[^\w\s\-\(\)]'), '').trim();
        if (clean.length >= 5 && clean.length <= 50) {
          if (provider != null &&
              !clean.toLowerCase().contains(provider.toLowerCase())) {
            return '$provider - $clean';
          }
          return clean;
        }
      }
    }

    // 2. Synthesize clean title from classification and provider
    final category = classification.category != 'Other'
        ? classification.category
        : classification.mappedRecordType;

    if (provider != null) {
      return '$provider - $category';
    }

    return category;
  }

  static String? _generateNeutralDescription({
    required String? provider,
    required String? doctor,
    required DocumentClassification classification,
  }) {
    final parts = <String>[];

    final cat = classification.category != 'Other'
        ? classification.category
        : classification.mappedRecordType;
    parts.add('$cat document');

    if (provider != null) {
      parts.add('from $provider');
    }

    if (doctor != null) {
      parts.add('issued by $doctor');
    }

    if (parts.length == 1) return null;

    final sentence = parts.join(' ');
    return '${sentence[0].toUpperCase()}${sentence.substring(1)}.';
  }
}
