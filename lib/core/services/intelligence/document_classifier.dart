import 'document_analysis_result.dart';

/// Conservative, rule-based medical document classifier.
///
/// Categorizes documents based on factual textual evidence into recognized
/// medical types and maps them to canonical NuroVed record types.
class _CategorySignature {
  final List<String> strongPatterns;
  final List<String> patterns;

  const _CategorySignature({
    required this.strongPatterns,
    required this.patterns,
  });
}

class DocumentClassifier {
  DocumentClassifier._();

  static const Map<String, _CategorySignature> _categories = {
    'Eye Examination': _CategorySignature(
      strongPatterns: [
        'visual acuity',
        'snellen chart',
        'intraocular pressure',
        'spectacle prescription',
        'eye examination',
        'eye exam',
        'pupillary distance',
        'distance vision',
        'near vision',
        'ophthalmology',
        'optometry',
        'refraction',
        'slit lamp',
        'fundus',
      ],
      patterns: [
        'sph',
        'cyl',
        'axis',
        'va',
        'ipd',
        'od',
        'os',
        'ou',
        'iop',
        'oculus dexter',
        'oculus sinister',
        'right eye',
        'left eye',
        'both eyes',
        'spherical',
        'cylindrical',
      ],
    ),
    'Lab': _CategorySignature(
      strongPatterns: [
        'pathology',
        'biochemistry',
        'hematology',
        'serum',
        'urinalysis',
        'lipid profile',
        'hba1c',
        'specimen',
        'reference range',
        'fasting blood sugar',
        'fasting glucose',
        'complete blood count',
        'diagnostic lab',
        'lab report',
        'test report',
      ],
      patterns: [
        'laboratory',
        'blood test',
        'hemoglobin',
        'platelet',
        'wbc',
        'rbc',
        'creatinine',
        'bilirubin',
        'cbc',
      ],
    ),
    'Prescription': _CategorySignature(
      strongPatterns: [
        'prescription',
        'medication order',
        'prescribed medications',
        'once daily',
        'twice daily',
        'thrice daily',
        'before meals',
        'after meals',
        'before food',
        'after food',
      ],
      patterns: [
        'rx',
        'dosage',
        'sig:',
        'tab.',
        'cap.',
        'syp.',
        'syrup',
        'dispense',
        'dispensed',
        'refill',
        'pharmacy',
        'tablet',
        'capsule',
      ],
    ),
    'Vaccinations': _CategorySignature(
      strongPatterns: [
        'vaccination certificate',
        'immunization card',
        'immunization record',
        'vaccine administration',
        'covaxin',
        'covishield',
        'booster dose',
        'batch number',
        'immunized on',
      ],
      patterns: [
        'vaccination',
        'vaccine',
        'immunization',
        'dose 1',
        'dose 2',
        'polio',
        'hepatitis',
        'tetanus',
        'bcg',
      ],
    ),
    'Bills': _CategorySignature(
      strongPatterns: [
        'tax invoice',
        'invoice no',
        'total amount',
        'amount payable',
        'payment received',
        'hospital bill',
        'medical bill',
        'bill of supply',
        'receipt voucher',
        'cash receipt',
        'gstin',
      ],
      patterns: [
        'invoice',
        'bill',
        'receipt',
        'subtotal',
        'cashier',
        'charges',
        'paid amount',
      ],
    ),
    "Doctor's Visit": _CategorySignature(
      strongPatterns: [
        'consultation note',
        'opd consultation',
        'outpatient department',
        'chief complaint',
        'history of present illness',
        'clinical observation',
        'follow-up visit',
        'physical examination',
      ],
      patterns: ['vital signs', 'doctor consultation', 'consultation', 'opd'],
    ),
    'Discharge Summary': _CategorySignature(
      strongPatterns: [
        'discharge summary',
        'date of admission',
        'date of discharge',
        'course in hospital',
        'condition at discharge',
        'discharge advice',
        'admission date',
        'discharge date',
        'hospital course',
      ],
      patterns: ['inpatient', 'discharge', 'admission'],
    ),
    'Imaging': _CategorySignature(
      strongPatterns: [
        'radiology report',
        'radiological findings',
        'computed tomography',
        'chest x-ray',
        'ultrasound report',
      ],
      patterns: [
        'x-ray',
        'ct scan',
        'mri',
        'ultrasound',
        'sonography',
        'radiology',
        'impression:',
      ],
    ),
    'Medical Certificate': _CategorySignature(
      strongPatterns: [
        'medical certificate',
        'certificate of fitness',
        'fitness certificate',
        'fit to resume work',
        'unfit for duty',
        'medical examination certificate',
        'this is to certify that',
      ],
      patterns: ['sick leave', 'medical leave', 'fitness'],
    ),
  };

  /// Evaluates [text] and returns a typed [DocumentClassification].
  static DocumentClassification classify(String text, {String? fileName}) {
    if (text.trim().isEmpty) {
      return DocumentClassification.unknown();
    }

    final lowerText = text.toLowerCase();
    String? bestCategory;
    int maxScore = 0;
    List<String> bestEvidence = [];

    for (final entry in _categories.entries) {
      final category = entry.key;
      final signature = entry.value;

      int score = 0;
      final evidence = <String>[];

      // Strong patterns (weight 3 each)
      for (final sp in signature.strongPatterns) {
        if (lowerText.contains(sp)) {
          score += 3;
          if (!evidence.contains(sp)) {
            evidence.add(sp);
          }
        }
      }

      // Standard patterns (weight 2 each with word boundary or substring)
      for (final p in signature.patterns) {
        final regex = RegExp(
          r'\b' + RegExp.escape(p) + r'\b',
          caseSensitive: false,
        );
        if (regex.hasMatch(text)) {
          score += 2;
          if (!evidence.contains(p)) {
            evidence.add(p);
          }
        }
      }

      if (score > maxScore) {
        maxScore = score;
        bestCategory = category;
        bestEvidence = evidence;
      }
    }

    if (bestCategory == null || maxScore < 2) {
      return DocumentClassification.unknown();
    }

    ConfidenceLevel confidence;
    if (maxScore >= 6) {
      confidence = ConfidenceLevel.high;
    } else if (maxScore >= 4) {
      confidence = ConfidenceLevel.medium;
    } else {
      confidence = ConfidenceLevel.low;
    }

    final mappedType = _mapToNuroVedRecordType(bestCategory);

    return DocumentClassification(
      category: bestCategory,
      mappedRecordType: mappedType,
      confidence: confidence,
      evidenceKeywords: bestEvidence,
    );
  }

  static String _mapToNuroVedRecordType(String category) {
    switch (category) {
      case 'Lab':
        return 'Lab';
      case 'Vaccinations':
        return 'Vaccinations';
      case 'Bills':
        return 'Bills';
      case 'Prescription':
      case "Doctor's Visit":
      case 'Discharge Summary':
      case 'Imaging':
      default:
        return 'Medical Records';
    }
  }
}
