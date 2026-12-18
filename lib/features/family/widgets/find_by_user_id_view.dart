import 'package:flutter/material.dart';
import '../../../../core/localization/app_localizations_extension.dart';
import '../../../../core/services/qr_payload_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../controllers/family_controller.dart';
import 'reciprocal_consent_sheet.dart';

/// View allowing users to enter a NuroVed ID, preview the account, and send a connection request.
class FindByUserIdView extends StatefulWidget {
  final DateTime Function()? nowProvider;

  const FindByUserIdView({super.key, this.nowProvider});

  @override
  State<FindByUserIdView> createState() => _FindByUserIdViewState();
}

class _FindByUserIdViewState extends State<FindByUserIdView> {
  final FamilyController _controller = FamilyController();
  final TextEditingController _idController = TextEditingController();
  bool _isLoading = false;
  String? _errorMessage;
  DateTime? _lastLookupTime;
  static const _cooldown = Duration(milliseconds: 1500);

  @override
  void dispose() {
    _idController.dispose();
    super.dispose();
  }

  Future<void> _findAccount() async {
    if (_isLoading) return;

    final now = widget.nowProvider?.call() ?? DateTime.now();
    if (_lastLookupTime != null && now.difference(_lastLookupTime!) < _cooldown) {
      return;
    }

    final query = _idController.text.trim().toUpperCase();
    if (query.isEmpty || !QrPayloadService.isValidNurovedId(query)) {
      setState(() => _errorMessage = context.l10n.familyInvalidIdError);
      return;
    }

    _lastLookupTime = now;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final lookup = await _controller.lookupUserByNurovedId(query);
    if (!mounted) return;

    setState(() => _isLoading = false);

    lookup.when(
      success: (user) {
        if (user == null) {
          setState(() {
            _errorMessage = context.l10n.familyUserNotFoundError(query);
          });
        } else {
          // Show bottom sheet to confirm relation and send request
          showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (ctx) => SendConnectionRequestSheet(targetUser: user),
          );
        }
      },
      failure: (f) {
        setState(() => _errorMessage = f.message);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 15,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.person_search, color: AppColors.primaryTeal, size: 24),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.l10n.familyFindByUserIdTab,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF2C4E4E),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            context.l10n.familyEnterNurovedIdHint,
            style: const TextStyle(fontSize: 13, color: Color(0xFF5A6A6A)),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _idController,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              hintText: 'e.g. NV-7890-1234',
              prefixIcon: const Icon(Icons.badge_outlined, color: AppColors.primaryTeal),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: AppColors.primaryTeal, width: 2),
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            ),
            onSubmitted: _isLoading ? null : (_) => _findAccount(),
          ),
          if (_errorMessage != null) ...[
            const SizedBox(height: 10),
            Text(
              _errorMessage!,
              style: const TextStyle(color: Colors.red, fontSize: 13),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _isLoading ? null : _findAccount,
              icon: _isLoading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.search),
              label: Text(context.l10n.familyFindUserBtn),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryTeal,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
