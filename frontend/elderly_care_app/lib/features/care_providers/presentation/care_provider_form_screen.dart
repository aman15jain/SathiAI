import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/errors/app_failure.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/care_tokens.dart';
import '../../../shared/widgets/big_button.dart';
import '../../../core/utils/validators.dart';
import '../application/care_providers_providers.dart';
import '../data/care_providers_repository.dart';
import '../domain/care_provider.dart';

/// Caregiver-only: add a care provider for a linked elder, or edit one ([existing]).
class CareProviderFormScreen extends ConsumerStatefulWidget {
  const CareProviderFormScreen({super.key, required this.elderId, this.existing, this.initialService});

  final String elderId;
  final CareProvider? existing;
  final String? initialService;

  @override
  ConsumerState<CareProviderFormScreen> createState() => _CareProviderFormScreenState();
}

class _CareProviderFormScreenState extends ConsumerState<CareProviderFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.existing?.name ?? '');
  late final _phone = TextEditingController(text: widget.existing?.phone ?? '');
  late final _organization = TextEditingController(text: widget.existing?.organization ?? '');
  late final _visits = TextEditingController(text: widget.existing?.visitSchedule ?? '');
  late final _notes = TextEditingController(text: widget.existing?.notes ?? '');
  late String _service =
      widget.existing?.serviceType ?? (careServiceTypes.contains(widget.initialService) ? widget.initialService! : careServiceTypes.first);
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_name, _phone, _organization, _visits, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final s = AppStrings.of(context);
    final input = CareProviderInput(
      serviceType: _service,
      name: _name.text,
      phone: _phone.text,
      organization: _organization.text,
      visitSchedule: _visits.text,
      notes: _notes.text,
    );
    setState(() => _saving = true);
    try {
      final repo = ref.read(careProvidersRepositoryProvider);
      if (widget.existing == null) {
        await repo.create(widget.elderId, input);
      } else {
        await repo.update(widget.existing!.id, input);
      }
      ref.invalidate(careProvidersProvider(widget.elderId));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s.providerSaved)));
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
    const gap = SizedBox(height: CareSpacing.md);

    return Scaffold(
      appBar: AppBar(title: Text(widget.existing == null ? s.addProvider : s.editProvider)),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(CareSpacing.screenH - 4, CareSpacing.md, CareSpacing.screenH - 4, CareSpacing.xl),
            children: [
              DropdownButtonFormField<String>(
                initialValue: _service,
                decoration: InputDecoration(labelText: s.serviceType, prefixIcon: Icon(careServiceIcon(_service))),
                items: [for (final t in careServiceTypes) DropdownMenuItem(value: t, child: Text(s.serviceLabel(t)))],
                onChanged: _saving ? null : (v) => setState(() => _service = v ?? _service),
              ),
              gap,
              TextFormField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                maxLength: 120,
                decoration: InputDecoration(labelText: s.providerName, prefixIcon: const Icon(Icons.person_outline)),
                validator: (v) => (v == null || v.trim().isEmpty) ? s.nameRequired : null,
              ),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(labelText: s.providerPhone, helperText: s.whatsAppHint, helperMaxLines: 2, prefixIcon: const Icon(Icons.phone_outlined)),
                validator: (v) => Validators.isValidPhone(v?.trim() ?? '') ? null : s.invalidPhone,
              ),
              gap,
              TextFormField(
                controller: _organization,
                maxLength: 120,
                decoration: InputDecoration(labelText: s.organizationOptional, prefixIcon: const Icon(Icons.business_outlined)),
              ),
              TextFormField(
                controller: _visits,
                maxLength: 120,
                decoration: InputDecoration(labelText: s.visitTimesOptional, hintText: s.visitTimesHint, prefixIcon: const Icon(Icons.event_repeat)),
              ),
              TextFormField(
                controller: _notes,
                maxLength: 500,
                maxLines: 3,
                decoration: InputDecoration(labelText: s.notesOptional, prefixIcon: const Icon(Icons.notes)),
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
