import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../core/utils/validators.dart';
import '../../../shared/widgets/big_button.dart';
import '../../auth/application/auth_controller.dart';

/// Edit Profile (both roles): name, optional phone and language. Email and role can't change.
class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});

  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late String _language;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final auth = ref.read(authControllerProvider);
    final user = auth is AuthAuthenticated ? auth.user : null;
    _name = TextEditingController(text: user?.fullName ?? '');
    _phone = TextEditingController(text: user?.phone ?? '');
    _language = appLocaleFor(user?.preferredLanguage).languageCode;
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final auth = ref.read(authControllerProvider);
    final user = auth is AuthAuthenticated ? auth.user : null;
    if (user == null) return;

    // Send only what changed, so an untouched field is never overwritten.
    final name = _name.text.trim();
    final phone = _phone.text.trim();
    final nameChanged = name != (user.fullName ?? '');
    final phoneChanged = phone != (user.phone ?? '');
    final languageChanged = _language != user.preferredLanguage;
    if (!nameChanged && !phoneChanged && !languageChanged) {
      context.pop();
      return;
    }

    setState(() => _saving = true);
    try {
      await ref.read(authControllerProvider.notifier).updateProfile(
        fullName: nameChanged ? name : null,
        phone: phoneChanged ? phone : null,
        preferredLanguage: languageChanged ? _language : null,
      );
      if (!mounted) return;
      // Read the strings again: the language may just have changed.
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppStrings.forLanguage(_language).profileSaved)));
      context.pop();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppFailure.fromError(e).message)));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final auth = ref.watch(authControllerProvider);
    final email = auth is AuthAuthenticated ? auth.user.email : '';

    return Scaffold(
      appBar: AppBar(title: Text(s.editProfile)),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.md, CareSpacing.screenH - 4, CareSpacing.xl),
            children: [
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(labelText: s.fullName, prefixIcon: const Icon(Icons.person_outline)),
                maxLength: 120,
                validator: (v) => (v == null || v.trim().isEmpty) ? s.nameRequired : null,
              ),
              const SizedBox(height: CareSpacing.sm),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(labelText: s.phoneOptional, prefixIcon: const Icon(Icons.phone_outlined)),
                validator: (v) {
                  final t = v?.trim() ?? '';
                  return t.isEmpty || Validators.isValidPhone(t) ? null : s.invalidPhone;
                },
              ),
              const SizedBox(height: CareSpacing.lg),
              DropdownButtonFormField<String>(
                initialValue: _language,
                decoration: InputDecoration(labelText: s.language, prefixIcon: const Icon(Icons.translate)),
                items: [for (final l in appLanguages) DropdownMenuItem(value: l.code, child: Text(l.label))],
                onChanged: _saving ? null : (v) => setState(() => _language = v ?? _language),
              ),
              const SizedBox(height: CareSpacing.xs),
              Text(s.languageNote, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: CareSpacing.lg),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.email_outlined),
                title: Text(email),
                subtitle: Text(s.emailCannotChange),
              ),
              const SizedBox(height: CareSpacing.lg),
              BigButton(label: s.save, icon: Icons.check, isLoading: _saving, onPressed: _save),
            ],
          ),
        ),
      ),
    );
  }
}
