import 'package:flutter/material.dart';
import '../../models/applicant_profile.dart';
import '../../models/vault_entry.dart';
import '../../services/auth_service.dart';
import '../../services/vault_service.dart';
import '../../widgets/app_theme.dart';

/// আবেদন প্রোফাইল — চাকরির আবেদন ফর্ম অটোফিলের তথ্য। চাকরি হাব থেকে খোলে।
/// তথ্য এনক্রিপ্টেড স্টোরেজেই থাকে (VaultService), খোলার আগে
/// ফিঙ্গারপ্রিন্ট/PIN যাচাই লাগে।
class ApplicantProfileScreen extends StatefulWidget {
  const ApplicantProfileScreen({super.key});
  @override State<ApplicantProfileScreen> createState() => _ApplicantProfileScreenState();
}

class _ApplicantProfileScreenState extends State<ApplicantProfileScreen> {
  final Map<String, TextEditingController> _ctrls = {
    for (final f in ApplicantProfile.fields) f.key: TextEditingController(),
  };
  VaultEntry? _existing;
  bool _loading = true;
  bool _authed = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    for (final c in _ctrls.values) { c.dispose(); }
    super.dispose();
  }

  Future<void> _init() async {
    final ok = await AuthService.authenticate(reason: 'আবেদন প্রোফাইল খুলতে যাচাই করো');
    if (!ok) {
      if (mounted) Navigator.pop(context);
      return;
    }
    final all = await VaultService.getAll();
    _existing = all.where((e) => e.type == 'profile').firstOrNull;
    if (_existing != null) {
      final prof = ApplicantProfile.decode(_existing!.secret);
      for (final f in ApplicantProfile.fields) {
        _ctrls[f.key]?.text = prof.get(f.key);
      }
    }
    if (mounted) setState(() { _authed = true; _loading = false; });
  }

  Future<void> _save() async {
    final prof = ApplicantProfile({
      for (final f in ApplicantProfile.fields) f.key: _ctrls[f.key]?.text ?? '',
    });
    if (prof.filledKeys.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('কমপক্ষে একটা তথ্য দাও')));
      return;
    }
    setState(() => _saving = true);
    final n = DateTime.now().millisecondsSinceEpoch;
    final entry = VaultEntry(
      id: _existing?.id ?? 'v_$n',
      type: 'profile',
      title: 'আবেদন প্রোফাইল',
      secret: prof.encode(),
      createdAt: _existing?.createdAt ?? n,
      updatedAt: n,
    );
    try {
      if (_existing != null) {
        await VaultService.update(entry);
      } else {
        await VaultService.insert(entry);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('সেভ হয়নি — আবার চেষ্টা করো')));
      }
      return;
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('আবেদন প্রোফাইল সেভ হয়েছে')));
      Navigator.pop(context);
    }
  }

  Future<void> _delete() async {
    final e = _existing;
    if (e == null) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('প্রোফাইল মুছবে?'),
        content: const Text('আবেদন প্রোফাইলের সব তথ্য মুছে যাবে।'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('না')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('মুছো')),
        ],
      ),
    );
    if (yes != true) return;
    await VaultService.delete(e.id);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        title: const Text('আবেদন প্রোফাইল'),
        actions: [
          if (_existing != null)
            IconButton(
              icon: Icon(Icons.delete_outline, color: AppTheme.danger),
              tooltip: 'প্রোফাইল মুছো',
              onPressed: _saving ? null : _delete,
            ),
          TextButton.icon(
            onPressed: (_loading || _saving) ? null : _save,
            icon: _saving
                ? const SizedBox(width: 16, height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.accent))
                : Icon(Icons.check, size: 18, color: AppTheme.accent),
            label: Text('সেভ', style: TextStyle(
                color: AppTheme.accent, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AppTheme.accent))
          : !_authed
              ? const SizedBox.shrink()
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('চাকরির আবেদন ফর্মে অটোফিল হবে এই তথ্য দিয়ে। যা লাগবে না তা ফাঁকা রাখো। '
                        'তথ্য এনক্রিপ্ট করে রাখা হয়।',
                        style: TextStyle(color: AppTheme.textMuted, fontSize: 12.5)),
                    const SizedBox(height: 16),
                    for (final f in ApplicantProfile.fields) ...[
                      Text(f.label, style: TextStyle(
                          color: AppTheme.textSecondary, fontSize: 12, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _ctrls[f.key],
                        maxLines: f.key.contains('Address') ? 2 : 1,
                        style: TextStyle(color: AppTheme.textPrimary),
                        decoration: InputDecoration(
                          hintText: f.hint,
                          hintStyle: TextStyle(color: AppTheme.textMuted),
                          filled: true, fillColor: AppTheme.bg2,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(color: AppTheme.border)),
                          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10),
                              borderSide: const BorderSide(color: AppTheme.accent, width: 2)),
                          contentPadding: const EdgeInsets.all(12),
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
                  ]),
                ),
    );
  }
}
