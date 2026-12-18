import '../services/intelligence/clinical_extraction_models.dart';

/// Result of date parsing with ambiguity detection for clinical document dates.
class ParsedDateResult {
  final DateTime? date;
  final String? rawText;
  final bool isAmbiguous;

  const ParsedDateResult({this.date, this.rawText, this.isAmbiguous = false});

  bool get hasValidDate => date != null && !isAmbiguous;
}

/// Utility for timezone-safe date parsing, formatting, and timeline grouping.
class DateParser {
  DateParser._();

  static const List<String> _months = [
    'january',
    'february',
    'march',
    'april',
    'may',
    'june',
    'july',
    'august',
    'september',
    'october',
    'november',
    'december',
  ];

  static int _monthIndex(String monthStr) {
    final lower = monthStr.toLowerCase();
    for (int i = 0; i < _months.length; i++) {
      if (_months[i].startsWith(lower) || _months[i] == lower) {
        return i + 1;
      }
    }
    return -1;
  }

  static DateTime? _createStrictDate(int year, int month, int day) {
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final dt = DateTime(year, month, day);
    if (dt.year != year || dt.month != month || dt.day != day) {
      return null;
    }
    return dt;
  }

  /// Parses a clinical date string with ambiguity detection against document context.
  static ParsedDateResult parseContextual(
    String input, {
    String? surroundingText,
  }) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return const ParsedDateResult();

    // 1. Check ISO 8601 YYYY-MM-DD
    final isoRegex = RegExp(
      r'^(\d{4})[-\/\.](\d{1,2})[-\/\.](\d{1,2})(?:T.*)?$',
    );
    final isoMatch = isoRegex.firstMatch(trimmed);
    if (isoMatch != null) {
      final y = int.tryParse(isoMatch.group(1)!);
      final m = int.tryParse(isoMatch.group(2)!);
      final d = int.tryParse(isoMatch.group(3)!);
      if (y != null && m != null && d != null) {
        final dt = _createStrictDate(y, m, d);
        if (dt != null) {
          return ParsedDateResult(
            date: dt,
            rawText: trimmed,
            isAmbiguous: false,
          );
        }
      }
    }

    // 2. Named month: e.g. "03-Sep-2025", "29 february 2024", "12-Oct-2025", "3 September 2025", "12th May 2023"
    final namedMonthRegex = RegExp(
      r'^(\d{1,2})(?:st|nd|rd|th)?[\s\-\/\.]([a-zA-Z]+)[\s\-\/\.](\d{2,4})$',
    );
    final namedMatch = namedMonthRegex.firstMatch(trimmed);
    if (namedMatch != null) {
      final day = int.tryParse(namedMatch.group(1)!);
      final monthStr = namedMatch.group(2)!;
      var year = int.tryParse(namedMatch.group(3)!);

      final monthIndex = _monthIndex(monthStr);
      if (day != null && year != null && monthIndex != -1) {
        if (year < 100) {
          year += (year > 50 ? 1900 : 2000);
        }
        final dt = _createStrictDate(year, monthIndex, day);
        if (dt != null) {
          return ParsedDateResult(
            date: dt,
            rawText: trimmed,
            isAmbiguous: false,
          );
        }
      }
    }

    // 3. Named month prefix: e.g. "Sep 03, 2025", "September 3, 2025", "August 15th 2023"
    final prefixMonthRegex = RegExp(
      r'^([a-zA-Z]+)\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{2,4})$',
    );
    final prefixMatch = prefixMonthRegex.firstMatch(trimmed);
    if (prefixMatch != null) {
      final monthStr = prefixMatch.group(1)!;
      final day = int.tryParse(prefixMatch.group(2)!);
      var year = int.tryParse(prefixMonthRegex.firstMatch(trimmed)!.group(3)!);

      final monthIndex = _monthIndex(monthStr);
      if (day != null && year != null && monthIndex != -1) {
        if (year < 100) {
          year += (year > 50 ? 1900 : 2000);
        }
        final dt = _createStrictDate(year, monthIndex, day);
        if (dt != null) {
          return ParsedDateResult(
            date: dt,
            rawText: trimmed,
            isAmbiguous: false,
          );
        }
      }
    }

    // 4. Numeric separator: e.g. "03/09/2025" or "03-09-2025" or "25/09/2025"
    final numericRegex = RegExp(
      r'^(\d{1,2})[\/\-\.](\d{1,2})[\/\-\.](\d{2,4})$',
    );
    final numMatch = numericRegex.firstMatch(trimmed);
    if (numMatch != null) {
      final first = int.tryParse(numMatch.group(1)!);
      final second = int.tryParse(numMatch.group(2)!);
      var year = int.tryParse(numMatch.group(3)!);

      if (first != null && second != null && year != null) {
        if (year < 100) {
          year += (year > 50 ? 1900 : 2000);
        }

        // Case A: first > 12 -> MUST be day (DD/MM/YYYY)
        if (first > 12 && second <= 12) {
          final dt = _createStrictDate(year, second, first);
          if (dt != null) {
            return ParsedDateResult(
              date: dt,
              rawText: trimmed,
              isAmbiguous: false,
            );
          }
        }

        // Case B: second > 12 -> MUST be day (MM/DD/YYYY)
        if (second > 12 && first <= 12) {
          final dt = _createStrictDate(year, first, second);
          if (dt != null) {
            return ParsedDateResult(
              date: dt,
              rawText: trimmed,
              isAmbiguous: false,
            );
          }
        }

        // Case C: first == second (e.g. 05/05/2025)
        if (first == second && first <= 12) {
          final dt = _createStrictDate(year, first, second);
          if (dt != null) {
            return ParsedDateResult(
              date: dt,
              rawText: trimmed,
              isAmbiguous: false,
            );
          }
        }

        // Case D: both <= 12 and unequal -> ambiguous unless hint in surrounding text
        if (first <= 12 && second <= 12 && first != second) {
          final contextLower = surroundingText?.toLowerCase() ?? '';
          bool isDDMM = contextLower.contains('dd/mm/yyyy') ||
              contextLower.contains('dd-mm-yyyy') ||
              contextLower.contains('dd.mm.yyyy');
          bool isMMDD = contextLower.contains('mm/dd/yyyy') ||
              contextLower.contains('mm-dd-yyyy') ||
              contextLower.contains('mm.dd.yyyy');

          // If not explicitly indicated in format label, check if any other date
          // in the same document context unambiguously establishes the date format convention.
          if (!isDDMM && !isMMDD && surroundingText != null) {
            final otherMatches = RegExp(
              r'\b(\d{1,2})[\/\-\.](\d{1,2})[\/\-\.](\d{2,4})\b',
            ).allMatches(surroundingText);

            for (final m in otherMatches) {
              final d1 = int.tryParse(m.group(1)!);
              final d2 = int.tryParse(m.group(2)!);
              if (d1 != null && d2 != null) {
                // If first component > 12 and second <= 12, document format is DD/MM/YYYY
                if (d1 > 12 && d2 <= 12) {
                  isDDMM = true;
                  break;
                }
                // If second component > 12 and first <= 12, document format is MM/DD/YYYY
                if (d2 > 12 && d1 <= 12) {
                  isMMDD = true;
                  break;
                }
              }
            }
          }

          // Check for Indian context (Indian hospitals, labs, cities, states, pin codes, etc.)
          if (!isDDMM && !isMMDD && surroundingText != null && surroundingText.trim().isNotEmpty) {
            final lower = surroundingText.toLowerCase();
            final hasIndianProvider = RegExp(
              r'\b(apollo|fortis|max|aiims|metropolis|thyrocare|srl|dr\s*lal|lal\s*path|medanta|manipal|narayana|aster|care\s*hospital|kims|apex)\b',
            ).hasMatch(lower);
            final hasIndianGeo = RegExp(
              r'\b(india|delhi|mumbai|bangalore|bengaluru|hyderabad|ahmedabad|chennai|kolkata|surat|pune|jaipur|lucknow|kanpur|nagpur|indore|thane|bhopal|visakhapatnam|vadodara|patna|ludhiana|agra|nashik|rajkot|varanasi|amritsar|allahabad|prayagraj|ranchi|coimbatore|raipur|chandigarh|guwahati|mysore|gurgaon|gurugram|noida|kochi|dehradun|kerala|gujarat|maharashtra|karnataka|punjab|haryana|tamil\s*nadu|uttar\s*pradesh|rajasthan|bengal)\b',
            ).hasMatch(lower);
            final hasIndianContact = RegExp(
              r'(\+91|pin\s*code|pin\s*:\s*\d{6}|\b[1-9]\d{5}\b)',
            ).hasMatch(lower);

            if (hasIndianProvider || hasIndianGeo || hasIndianContact) {
              isDDMM = true;
            }
          }

          if (isDDMM) {
            final dt = _createStrictDate(year, second, first);
            if (dt != null) {
              return ParsedDateResult(
                date: dt,
                rawText: trimmed,
                isAmbiguous: false,
              );
            }
          } else if (isMMDD) {
            final dt = _createStrictDate(year, first, second);
            if (dt != null) {
              return ParsedDateResult(
                date: dt,
                rawText: trimmed,
                isAmbiguous: false,
              );
            }
          }

          // Genuinely ambiguous! Do not silently guess
          return ParsedDateResult(
            date: null,
            rawText: trimmed,
            isAmbiguous: true,
          );
        }
      }
    }

    return ParsedDateResult(rawText: trimmed);
  }

  /// Parses a string or DateTime into a timezone-safe [DateTime].
  static DateTime? parse(dynamic input) {
    if (input == null) return null;
    if (input is DateTime) return input;
    if (input is! String) return null;

    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;

    final contextual = parseContextual(trimmed);
    if (contextual.date != null) return contextual.date;

    return DateTime.tryParse(trimmed);
  }

  /// Formats date for user-facing display (e.g. "10 January 2026").
  static String formatDisplay(DateTime? date) {
    if (date == null) return '';
    final monthName = _months[date.month - 1];
    final capitalized = monthName[0].toUpperCase() + monthName.substring(1);
    return '${date.day} $capitalized ${date.year}';
  }

  /// Formats month and year for grouping (e.g. "January 2026").
  static String formatMonthYear(DateTime? date) {
    if (date == null) return '';
    final monthName = _months[date.month - 1];
    final capitalized = monthName[0].toUpperCase() + monthName.substring(1);
    return '$capitalized ${date.year}';
  }

  /// Compares two dates for same calendar day ignoring time.
  static bool isSameDay(DateTime? a, DateTime? b) {
    if (a == null || b == null) return false;
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  /// Validates whether a candidate document date falls within a realistic medical timeframe.
  static bool isValidMedicalDate(DateTime date) {
    final now = DateTime.now();
    final minPast = DateTime(now.year - 100);
    final maxFuture = now.add(const Duration(days: 366));
    return date.isAfter(minPast) && date.isBefore(maxFuture);
  }

  /// Extracts ALL candidate dates across all pages of a document, retaining page provenance,
  /// surrounding snippet, semantic classification, and qualitative review state.
  static List<ExtractedDateCandidate> extractAllDateCandidates(String text) {
    if (text.trim().isEmpty) return const [];

    final candidates = <ExtractedDateCandidate>[];
    final lines = text.split(RegExp(r'\r?\n'));
    int currentPage = 1;

    final pageMarkerRegex = RegExp(r'^---\s*Page\s*(\d+)\s*---$');

    final dateTokenRegex = RegExp(
      r'\b(\d{4}[-\/\.]\d{1,2}[-\/\.]\d{1,2}|\d{1,2}(?:st|nd|rd|th)?[\s\-\/\.][A-Za-z]+[\s\-\/\.]\d{2,4}|[A-Za-z]+[\s\-\/\.]\d{1,2}(?:st|nd|rd|th)?,?[\s\-\/\.]\d{2,4}|\d{1,2}[-\/\.]\d{1,2}[-\/\.]\d{2,4})\b',
    );

    for (int lineIdx = 0; lineIdx < lines.length; lineIdx++) {
      final line = lines[lineIdx].trim();
      if (line.isEmpty) continue;

      final pageMatch = pageMarkerRegex.firstMatch(line);
      if (pageMatch != null) {
        currentPage = int.tryParse(pageMatch.group(1)!) ?? currentPage;
        continue;
      }

      final matches = dateTokenRegex.allMatches(line);
      for (final match in matches) {
        final rawToken = match.group(1)!;
        final normalizedToken = rawToken.replaceAllMapped(
          RegExp(r'(\d+)(?:st|nd|rd|th)', caseSensitive: false),
          (m) => m.group(1)!,
        );

        final parsed = parseContextual(normalizedToken, surroundingText: text);

        final beforeMatch = line.substring(0, match.start).trim();
        final prevLine = (lineIdx > 0) ? lines[lineIdx - 1].trim() : '';
        final contextSnippet = beforeMatch.isNotEmpty ? beforeMatch : prevLine;

        final semanticType = _classifyDateSemanticType(contextSnippet, line);

        final isAmbiguous = parsed.isAmbiguous;
        final isValid = parsed.hasValidDate && isValidMedicalDate(parsed.date!);

        FieldReviewState reviewState;
        if (isAmbiguous) {
          reviewState = FieldReviewState.needsReview;
        } else if (isValid) {
          reviewState = FieldReviewState.highConfidence;
        } else if (parsed.date != null && !isValidMedicalDate(parsed.date!)) {
          reviewState = FieldReviewState.needsReview;
        } else {
          reviewState = FieldReviewState.notDetected;
        }

        candidates.add(
          ExtractedDateCandidate(
            date: isValid ? parsed.date : null,
            rawText: rawToken,
            pageNumber: currentPage,
            nearbyLabel: contextSnippet.isNotEmpty ? contextSnippet : null,
            sourceSnippet: line,
            extractionMethod: 'regex_token',
            reviewState: reviewState,
            semanticType: semanticType,
            isAmbiguous: isAmbiguous,
          ),
        );
      }
    }

    return candidates;
  }

  static String _classifyDateSemanticType(String context, String fullLine) {
    // 1. Evaluate immediate context prefix before date first (highest accuracy when multiple dates share a line)
    final afterPrevDate = context.split(RegExp(r'\d{1,4}[-\/\.]\w+[-\/\.]\d{2,4}|\d{1,4}[-\/\.]\d{1,2}[-\/\.]\d{2,4}')).last.trim();
    final candidateContext = afterPrevDate.isNotEmpty ? afterPrevDate : context;
    final immediateType = _matchSemanticType(candidateContext);
    if (immediateType != 'unknownDate') {
      return immediateType;
    }

    // 2. Fall back to entire context or full line
    return _matchSemanticType('$context $fullLine');
  }

  static String _matchSemanticType(String text) {
    final lower = text.toLowerCase();

    // 1. Historical / DOB
    if (RegExp(
      r'\b(dob|birth|d\.o\.b|date\s*of\s*birth|born\s*on)\b',
    ).hasMatch(lower)) {
      return 'historicalDate';
    }

    // 2. Follow-up / Expiry
    if (RegExp(
      r'\b(next[\s\-]*visit|follow[\s\-]*up|review\s*on|next\s*review|valid\s*till|expiry)\b',
    ).hasMatch(lower)) {
      return 'followUpDate';
    }

    // 3. Admission
    if (RegExp(
      r'\b(admission\s*date|date\s*of\s*admission|admitted\s*on|doa)\b',
    ).hasMatch(lower) ||
        lower.contains('દાખલ') ||
        lower.contains('भर्ती')) {
      return 'admissionDate';
    }

    // 4. Discharge
    if (RegExp(
      r'\b(discharge\s*date|date\s*of\s*discharge|discharged\s*on|dod)\b',
    ).hasMatch(lower) ||
        lower.contains('રજા') ||
        lower.contains('डिस्चार्ज')) {
      return 'dischargeDate';
    }

    // 5. Consultation / Visit
    if (RegExp(
      r'\b(consultation\s*date|date\s*of\s*consultation|consultation|consulted\s*on|seen\s*by\s*doctor|doctor\s*consultation)\b',
    ).hasMatch(lower) ||
        lower.contains('મુલાકાત') ||
        lower.contains('परामर्श')) {
      return 'consultationDate';
    }

    if (RegExp(
      r'\b(encounter\s*date|date\s*of\s*visit|visit\s*date|opd\s*date|clinic\s*visit|seen\s*on)\b',
    ).hasMatch(lower)) {
      return 'encounterDate';
    }

    // 6. Appointment
    if (RegExp(
      r'\b(appointment\s*date|appt\s*date|appointment\s*on)\b',
    ).hasMatch(lower)) {
      return 'appointmentDate';
    }

    // 7. Prescription
    if (RegExp(
      r'\b(prescription\s*date|rx\s*date|date\s*of\s*rx|prescribed\s*on)\b',
    ).hasMatch(lower)) {
      return 'prescriptionDate';
    }

    // 8. Sample / Collection
    if (RegExp(
      r'\b(sample\s*(?:coll\w*|date|specimen)?|specimen\s*date|collection\s*date|coll\.?\s*date|blood\s*collected|drawn\s*on)\b',
    ).hasMatch(lower)) {
      return 'sampleDate';
    }

    // 9. Investigation / Test
    if (RegExp(
      r'\b(investigation\s*date|test\s*date|exam\s*date|examination\s*date|study\s*date|scanned\s*on)\b',
    ).hasMatch(lower)) {
      return 'investigationDate';
    }

    // 10. Result
    if (RegExp(
      r'\b(result\s*date|reported\s*on|authorized\s*on|verified\s*on|completed\s*on|release\s*date)\b',
    ).hasMatch(lower)) {
      return 'resultDate';
    }

    // 11. Report / Dated
    if (RegExp(
      r'\b(report\s*date|dated|issue\s*date|printed\s*on|date)\b',
    ).hasMatch(lower) ||
        lower.contains('તારીખ') ||
        lower.contains('दिनांक') ||
        lower.contains('तारीख')) {
      return 'reportDate';
    }

    return 'unknownDate';
  }

  /// Discovers discrete semantic dates with provenance and strict non-guessing rules.
  static List<SemanticDateResult> extractSemanticDates(String text) {
    if (text.trim().isEmpty) return const [];

    final results = <SemanticDateResult>[];
    final lines = text.split(RegExp(r'\r?\n'));

    // Semantic label specifications in priority order
    final labelSpecs = [
      (
        type: 'encounter',
        pattern: RegExp(
          r'(?:consultation\s*date|date\s*of\s*visit|visit\s*date|opd\s*date|encounter\s*date|seen\s*on|મુલાકાત\s*તારીખ|परामर्श\s*दिनांक)[\s.:]+([^\n\r,;]+)',
          caseSensitive: false,
        ),
      ),
      (
        type: 'prescription',
        pattern: RegExp(
          r'(?:prescription\s*date|rx\s*date|date\s*of\s*rx)[\s.:]+([^\n\r,;]+)',
          caseSensitive: false,
        ),
      ),
      (
        type: 'sample',
        pattern: RegExp(
          r'(?:sample\s*coll(?:ected|\.)?|collection\s*date|sample\s*date|specimen\s*date)[\s.:]+([^\n\r,;]+)',
          caseSensitive: false,
        ),
      ),
      (
        type: 'result',
        pattern: RegExp(
          r'(?:reported\s*on|report\s*date|result\s*date|release\s*date|authorized\s*date)[\s.:]+([^\n\r,;]+)',
          caseSensitive: false,
        ),
      ),
      (
        type: 'admission',
        pattern: RegExp(
          r'(?:date\s*of\s*admission|admission\s*date|admitted\s*on|doa|દાખલ\s*તારીખ|भर्ती\s*दिनांक)[\s.:]+([^\n\r,;]+)',
          caseSensitive: false,
        ),
      ),
      (
        type: 'discharge',
        pattern: RegExp(
          r'(?:date\s*of\s*discharge|discharge\s*date|discharged\s*on|dod|રજા\s*તારીખ|डिस्चार्ज\s*दिनांक)[\s.:]+([^\n\r,;]+)',
          caseSensitive: false,
        ),
      ),
      (
        type: 'report',
        pattern: RegExp(
          r'(?:dated|date|તારીખ|दिनांक|तारीख)[\s.:]+([^\n\r,;]+)',
          caseSensitive: false,
        ),
      ),
    ];

    // Exclusions to avoid extracting DOB, validity, or follow-up dates as encounter dates
    final exclusionPattern = RegExp(
      r'\b(dob|birth|valid\s*till|expiry|valid\s*upto|next\s*visit|follow\s*up\s*on)\b',
      caseSensitive: false,
    );

    for (final spec in labelSpecs) {
      for (final match in spec.pattern.allMatches(text)) {
        final snippet = match.group(0);
        final rawCandidate = match.group(1)?.trim() ?? '';
        if (rawCandidate.isEmpty) continue;

        // Verify not preceded or followed by exclusion words
        final lineContext = lines.firstWhere(
          (l) => l.contains(rawCandidate),
          orElse: () => '',
        );
        if (exclusionPattern.hasMatch(lineContext)) {
          continue;
        }

        // Extract first date-like token from candidate
        final dateTokenMatch = RegExp(
          r'([0-9]{4}[\/\-\.][0-9]{1,2}[\/\-\.][0-9]{1,2}|[0-9]{1,2}[\/\-\.][0-9]{1,2}[\/\-\.][0-9]{2,4}|[0-9]{1,2}[\s\-\/\.][A-Za-z]+[\s\-\/\.][0-9]{4}|[A-Za-z]+[\s\-\/\.][0-9]{1,2}(?:st|nd|rd|th)?,?[\s\-\/\.][0-9]{4})',
        ).firstMatch(rawCandidate);

        final token = dateTokenMatch?.group(1)?.trim() ?? rawCandidate;
        final parsed = parseContextual(token, surroundingText: text);

        if (parsed.hasValidDate && isValidMedicalDate(parsed.date!)) {
          results.add(
            SemanticDateResult(
              date: parsed.date,
              rawText: token,
              dateType: spec.type,
              isAmbiguous: false,
              sourceSnippet: snippet,
              explanation: 'Identified from label "${spec.type}" in document.',
            ),
          );
        } else if (parsed.isAmbiguous) {
          results.add(
            SemanticDateResult(
              date: null,
              rawText: token,
              dateType: spec.type,
              isAmbiguous: true,
              sourceSnippet: snippet,
              explanation:
                  'Date could not be reliably identified without confirmation ($token).',
            ),
          );
        }
      }
    }

    return results;
  }
}

/// Structured semantic date extraction result with classification and provenance.
class SemanticDateResult {
  final DateTime? date;
  final String? rawText;
  final String dateType;
  final bool isAmbiguous;
  final String? sourceSnippet;
  final String? explanation;

  const SemanticDateResult({
    this.date,
    this.rawText,
    required this.dateType,
    this.isAmbiguous = false,
    this.sourceSnippet,
    this.explanation,
  });

  bool get isValid => date != null && !isAmbiguous;
}
