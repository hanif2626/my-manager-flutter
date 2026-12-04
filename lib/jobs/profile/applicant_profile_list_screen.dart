import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/applicant_profile.dart';
import '../../models/vault_entry.dart';
import '../../services/auth_service.dart';
import '../../services/vault_service.dart';
import '../../widgets/app_theme.dart';
import 'applicant_profile_screen.dart';

/// আবেদন প্রোফাইলের তালিকা — একাধিক প্রোফাইল রাখা যায়।
/// ডিফল্ট প্রোফাইল অটোফিলে আগে আসে; অন্য প্রোফাইল অটোফিলের সময় বেছে নেওয়া যায়।
class ApplicantProfileListScreen extends StatefulWidget {
  const ApplicantProfileListScreen({super.key});
  @override State<ApplicantProfileListScreen> createState() => _ApplicantProfileListScreenState();
}

class _ApplicantProfileListScreenState extends State<ApplicantProfileListScreen> {
  List<VaultEntry> _profiles = [];
  String? _defaultId;
  bool _loading = true;
  bool _authed = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final ok = await AuthService.authenticate(reason: 'আবেদন প্রোফাইল খুলতে যাচাই করো');
    if (!ok) {
      if (mounted) Navigator.pop(context);
      return;
    }
    _authed = true;
    await _load();
  }

  Future<void> _load() async {
    final all = await VaultService.getAll();
    final profiles = all.where((e) => e.type == 'profile').toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final prefs = await SharedPreferences.getInstance();
    var defaultId = prefs.getString('af_default_profile_id');
    if (profiles.isNotEmpty && !profiles.any((e) => e.id == defaultId)) {
      defaultId = profiles.first.id;
      await prefs.setString('af_default_profile_id', defaultId);
    }
    if (mounted) {
      setState(() {
        _profiles = profiles;
        _defaultId = defaultId;
        _loading = false;
      });
    }
  }

  Future<void> _open(String? entryId) async {
    await Navigator.push(context, MaterialPageRoute(
      builder: (_) => ApplicantProfileScreen(entryId: entryId, skipAuth: true),
    ));
    await _load();
  }

  Future<void> _setDefault(VaultEntry e) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('af_default_profile_id', e.id);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(title: const Text('আবেদন প্রোফাইল')),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppTheme.accent,
        foregroundColor: Colors.white,
        onPressed: _loading ? null : () => _open(null),
        icon: const Icon(Icons.add),
        label: const Text('নতুন প্রোফাইল'),
      ),
      body: _loading || !_authed
          ? const Center(child: CircularProgressIndicator(color: AppTheme.accent))
          : _profiles.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('কোনো আবেদন প্রোফাইল নেই',
                          style: TextStyle(color: AppTheme.textPrimary, fontSize: 16, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      Text('নতুন প্রোফাইল যোগ করলে চাকরির ফর্মে অটোফিল হবে।',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
                    ]),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                  itemCount: _profiles.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final e = _profiles[i];
                    final prof = ApplicantProfile.decode(e.secret);
                    final isDefault = e.id == _defaultId;
                    final subtitle = [
                      if (prof.has('nameEn')) prof.get('nameEn'),
                      if (prof.has('mobile')) prof.get('mobile'),
                    ].join(' · ');
                    return Card(
                      color: AppTheme.bg2,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: isDefault ? AppTheme.accent : AppTheme.border),
                      ),
                      child: ListTile(
                        leading: Icon(isDefault ? Icons.star : Icons.badge_outlined,
                            color: isDefault ? AppTheme.accent : AppTheme.textMuted),
                        title: Text(e.title,
                            style: TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.w700)),
                        subtitle: Text(
                          isDefault ? 'ডিফল্ট প্রোফাইল${subtitle.isEmpty ? '' : ' · $subtitle'}' : subtitle,
                          style: TextStyle(color: AppTheme.textMuted, fontSize: 12.5),
                        ),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) {
                            if (v == 'default') _setDefault(e);
                            if (v == 'edit') _open(e.id);
                          },
                          itemBuilder: (_) => [
                            const PopupMenuItem(value: 'edit', child: Text('সম্পাদনা')),
                            if (!isDefault)
                              const PopupMenuItem(value: 'default', child: Text('ডিফল্ট করো')),
                          ],
                        ),
                        onTap: () => _open(e.id),
                      ),
                    );
                  },
                ),
    );
  }
}
