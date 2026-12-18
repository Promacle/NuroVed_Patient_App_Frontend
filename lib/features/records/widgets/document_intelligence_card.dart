import 'package:flutter/material.dart';
import '../../../../core/localization/app_localizations_extension.dart';
import '../../../../core/services/intelligence/document_analysis_result.dart';
import '../../../../core/theme/app_colors.dart';

/// Interactive review card displaying asynchronous on-device document intelligence suggestions,
/// category recommendations, and patient profile mismatch advisories.
class DocumentIntelligenceCard extends StatelessWidget {
  final DocumentAnalysisResult result;
  final String currentSelectedRecordType;
  final ValueChanged<String> onSwitchCategory;
  final VoidCallback onRetry;
  final VoidCallback onDismissSuggestion;
  final VoidCallback? onSkip;
  final bool isCategorySuggestionDismissed;
  final String? stageMessage;
  final int? currentPage;
  final int? totalPages;

  const DocumentIntelligenceCard({
    super.key,
    required this.result,
    required this.currentSelectedRecordType,
    required this.onSwitchCategory,
    required this.onRetry,
    required this.onDismissSuggestion,
    this.onSkip,
    this.isCategorySuggestionDismissed = false,
    this.stageMessage,
    this.currentPage,
    this.totalPages,
  });

  @override
  Widget build(BuildContext context) {
    if (result.status == AnalysisStatus.idle) {
      return const SizedBox.shrink();
    }

    if (result.status == AnalysisStatus.analyzing) {
      return _buildAnalyzingState(context);
    }

    if (result.status == AnalysisStatus.failed) {
      return _buildFailedState(context);
    }

    if (result.status == AnalysisStatus.completed) {
      if (!result.metadata.hasAnyField &&
          result.classification.confidence == ConfidenceLevel.unknown) {
        return _buildNoTextFoundState(context);
      }
      return _buildSuggestionsCard(context);
    }

    return const SizedBox.shrink();
  }

  Widget _buildAnalyzingState(BuildContext context) {
    final hasPageInfo =
        currentPage != null && totalPages != null && totalPages! > 1;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.primaryTeal.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: AppColors.primaryTeal,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  stageMessage ?? context.l10n.intelligenceAnalyzing,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: Color(0xFF2C4E4E),
                  ),
                ),
                Text(
                  hasPageInfo
                      ? 'Processing page $currentPage of $totalPages'
                      : context.l10n.intelligenceExtractingText,
                  style: const TextStyle(
                    color: AppColors.textGrey,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          if (onSkip != null)
            TextButton(
              onPressed: onSkip,
              child: Text(
                context.l10n.intelligenceSkip,
                style: const TextStyle(color: AppColors.textGrey, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFailedState(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7ED),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.orange.shade200),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: Colors.orange, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              result.errorMessage ?? context.l10n.intelligenceNoTextFound,
              style: const TextStyle(fontSize: 12, color: Colors.black87),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            child: Text(
              context.l10n.intelligenceRetry,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 12,
                color: AppColors.primaryTeal,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoTextFoundState(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline, color: Colors.grey, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              context.l10n.intelligenceNoTextFound,
              style: const TextStyle(color: AppColors.textGrey, fontSize: 11),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            child: Text(
              context.l10n.intelligenceRetry,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 11,
                color: AppColors.primaryTeal,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSuggestionsCard(BuildContext context) {
    final metadata = result.metadata;
    final classification = result.classification;

    final showCategorySuggestion =
        !isCategorySuggestionDismissed &&
        classification.confidence != ConfidenceLevel.unknown &&
        classification.mappedRecordType.isNotEmpty &&
        classification.mappedRecordType.toLowerCase() !=
            currentSelectedRecordType.toLowerCase();

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF0FDF4),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.primaryTeal.withValues(alpha: 0.35),
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: AppColors.primaryTeal.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.auto_awesome,
                  color: AppColors.primaryTeal,
                  size: 16,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10n.intelligenceTitle,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: Color(0xFF1E3A3A),
                      ),
                    ),
                    Text(
                      context.l10n.intelligenceReviewedByYou,
                      style: const TextStyle(
                        color: AppColors.textGrey,
                        fontSize: 10,
                      ),
                    ),
                  ],
                ),
              ),
              _buildConfidenceBadge(context, classification.confidence),
            ],
          ),

          // Category suggestion alert pill
          if (showCategorySuggestion) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppColors.primaryTeal.withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.label_outline,
                    size: 16,
                    color: AppColors.primaryTeal,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.l10n.intelligenceSuggestedType(
                        classification.mappedRecordType,
                      ),
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1E3A3A),
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () =>
                        onSwitchCategory(classification.mappedRecordType),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primaryTeal,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        context.l10n.intelligenceSwitchType,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(Icons.close, size: 14, color: Colors.grey),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: onDismissSuggestion,
                    tooltip: context.l10n.intelligenceDismiss,
                  ),
                ],
              ),
            ),
          ],

          // Patient name mismatch warning
          if (result.patientNameMismatch &&
              result.detectedMismatchName != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.amber.shade300),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: Colors.amber,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.l10n.intelligencePatientMismatch(
                        result.detectedMismatchName!,
                      ),
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF92400E),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Extracted metadata fields summary
          if (metadata.hasAnyField) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (metadata.suggestedTitle != null)
                  _buildExtractedFieldChip(
                    icon: Icons.title,
                    label: metadata.suggestedTitle!,
                  ),
                if (metadata.formattedDate != null)
                  _buildExtractedFieldChip(
                    icon: Icons.calendar_today,
                    label: metadata.formattedDate!,
                  ),
                if (metadata.doctorName != null)
                  _buildExtractedFieldChip(
                    icon: Icons.person_outline,
                    label: metadata.doctorName!,
                  ),
                if (metadata.providerName != null)
                  _buildExtractedFieldChip(
                    icon: Icons.local_hospital_outlined,
                    label: metadata.providerName!,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildConfidenceBadge(
    BuildContext context,
    ConfidenceLevel confidence,
  ) {
    String label;
    Color color;

    switch (confidence) {
      case ConfidenceLevel.high:
        label = context.l10n.intelligenceConfidenceHigh;
        color = const Color(0xFF15803D);
        break;
      case ConfidenceLevel.medium:
        label = context.l10n.intelligenceConfidenceMedium;
        color = const Color(0xFFB45309);
        break;
      case ConfidenceLevel.low:
      case ConfidenceLevel.unknown:
        label = context.l10n.intelligenceConfidenceLow;
        color = Colors.grey.shade700;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 9,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildExtractedFieldChip({
    required IconData icon,
    required String label,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.black12, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: AppColors.primaryTeal),
          const SizedBox(width: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 10,
                color: Color(0xFF2C4E4E),
                fontWeight: FontWeight.w600,
              ),
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
        ],
      ),
    );
  }
}
