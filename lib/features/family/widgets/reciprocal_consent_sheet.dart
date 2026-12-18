import 'package:flutter/material.dart';
import '../../../../core/localization/app_localizations_extension.dart';
import '../../../../core/models/family_connection_request.dart';
import '../../../../core/models/user_public_profile.dart';
import '../../../../core/theme/app_colors.dart';
import '../controllers/family_controller.dart';

/// Bottom sheet for accepting an incoming request with reciprocal relation consent.
class ReciprocalConsentSheet extends StatefulWidget {
  final FamilyConnectionRequest request;

  const ReciprocalConsentSheet({super.key, required this.request});

  @override
  State<ReciprocalConsentSheet> createState() => _ReciprocalConsentSheetState();
}

class _ReciprocalConsentSheetState extends State<ReciprocalConsentSheet> {
  final FamilyController _controller = FamilyController();
  late String _selectedRelation;
  bool _isSubmitting = false;

  final List<String> _relations = [
    'Spouse',
    'Father',
    'Mother',
    'Son',
    'Daughter',
    'Brother',
    'Sister',
    'Parent',
    'Child',
    'Relative',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
    // Default reciprocal relation hint
    _selectedRelation = _inferReciprocal(widget.request.relation);
  }

  String _inferReciprocal(String rel) {
    switch (rel.toLowerCase()) {
      case 'father':
      case 'mother':
      case 'parent':
        return 'Child';
      case 'son':
      case 'daughter':
      case 'child':
        return 'Parent';
      case 'spouse':
        return 'Spouse';
      case 'brother':
      case 'sister':
        return 'Relative';
      default:
        return 'Relative';
    }
  }

  Future<void> _accept() async {
    setState(() => _isSubmitting = true);
    final result = await _controller.acceptConnectionRequest(
      widget.request.id,
      reciprocalRelation: _selectedRelation,
    );
    if (!mounted) return;
    setState(() => _isSubmitting = false);

    result.when(
      success: (member) {
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.l10n.familyRequestAcceptedSuccess(member.name),
            ),
            backgroundColor: AppColors.primaryTeal,
          ),
        );
      },
      failure: (f) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(f.message), backgroundColor: Colors.red),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.l10n.familyReciprocalConsentTitle,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Color(0xFF2C4E4E),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              context.l10n.familyReciprocalConsentPrompt(widget.request.senderName),
              style: const TextStyle(fontSize: 14, color: Color(0xFF5A6A6A)),
            ),
            const SizedBox(height: 16),
            // Requester Card
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.mintBackground,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: AppColors.primaryTeal,
                    radius: 22,
                    child: Text(
                      widget.request.senderName.isNotEmpty
                          ? widget.request.senderName[0].toUpperCase()
                          : 'U',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.request.senderName,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF2C4E4E),
                          ),
                        ),
                        Text(
                          widget.request.senderNurovedId,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.primaryTeal,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      widget.request.relation,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF2C4E4E),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            // Reciprocal relation picker
            DropdownButtonFormField<String>(
              initialValue: _selectedRelation,
              decoration: InputDecoration(
                labelText: context.l10n.familyRelationLabel,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
              ),
              items: _relations.map((r) {
                return DropdownMenuItem(value: r, child: Text(r));
              }).toList(),
              onChanged: (val) {
                if (val != null) setState(() => _selectedRelation = val);
              },
            ),
            const SizedBox(height: 16),
            // Privacy & Consent notice
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.security,
                    color: AppColors.primaryTeal,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.l10n.familyReciprocalConsentNotice,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF475569),
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _isSubmitting ? null : () => Navigator.pop(context),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(context.l10n.commonCancel),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _isSubmitting ? null : _accept,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryTeal,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: _isSubmitting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(context.l10n.familyConfirmAndConnect),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Bottom sheet to preview resolved user and send a connection request.
class SendConnectionRequestSheet extends StatefulWidget {
  final UserPublicProfile targetUser;

  const SendConnectionRequestSheet({super.key, required this.targetUser});

  @override
  State<SendConnectionRequestSheet> createState() =>
      _SendConnectionRequestSheetState();
}

class _SendConnectionRequestSheetState
    extends State<SendConnectionRequestSheet> {
  final FamilyController _controller = FamilyController();
  String _selectedRelation = 'Spouse';
  bool _isSubmitting = false;

  final List<String> _relations = [
    'Spouse',
    'Father',
    'Mother',
    'Son',
    'Daughter',
    'Brother',
    'Sister',
    'Parent',
    'Child',
    'Relative',
    'Other',
  ];

  Future<void> _send() async {
    setState(() => _isSubmitting = true);
    final result = await _controller.sendConnectionRequest(
      recipientNurovedId: widget.targetUser.nurovedId,
      relation: _selectedRelation,
    );
    if (!mounted) return;
    setState(() => _isSubmitting = false);

    result.when(
      success: (req) {
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.l10n.familyRequestSentSuccess(req.recipientName),
            ),
            backgroundColor: AppColors.primaryTeal,
          ),
        );
      },
      failure: (f) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(f.message), backgroundColor: Colors.red),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.l10n.familyUserFoundHeader,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Color(0xFF2C4E4E),
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.mintBackground,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    backgroundColor: AppColors.primaryTeal,
                    radius: 22,
                    child: Text(
                      widget.targetUser.displayName.isNotEmpty
                          ? widget.targetUser.displayName[0].toUpperCase()
                          : 'U',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.targetUser.displayName,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF2C4E4E),
                          ),
                        ),
                        Text(
                          widget.targetUser.nurovedId,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.primaryTeal,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    Icons.check_circle,
                    color: AppColors.primaryTeal,
                    size: 20,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            DropdownButtonFormField<String>(
              initialValue: _selectedRelation,
              decoration: InputDecoration(
                labelText: context.l10n.familySelectRelationPrompt,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
              ),
              items: _relations.map((r) {
                return DropdownMenuItem(value: r, child: Text(r));
              }).toList(),
              onChanged: (val) {
                if (val != null) setState(() => _selectedRelation = val);
              },
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.lock_outline,
                    color: Color(0xFF475569),
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.l10n.familyMedicalAccessSeparationNotice,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF475569),
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _isSubmitting ? null : _send,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryTeal,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: _isSubmitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(context.l10n.familySendConnectionRequest),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
