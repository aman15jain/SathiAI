import 'package:material_ui/material_ui.dart';

/// Backend `CareServiceType` values, in display order.
const careServiceTypes = ['NURSING', 'ELDER_CARE', 'PHYSIOTHERAPY', 'COMPANION', 'OTHER'];

IconData careServiceIcon(String type) => switch (type) {
  'NURSING' => Icons.medical_services_outlined,
  'ELDER_CARE' => Icons.elderly,
  'PHYSIOTHERAPY' => Icons.accessibility_new,
  'COMPANION' => Icons.volunteer_activism_outlined,
  _ => Icons.support_agent,
};

/// Find Care: a professional the family already uses for one elder. Everything here was typed
/// in by a linked caregiver; SathiAI never lists, rates, prices or books providers.
class CareProvider {
  const CareProvider({
    required this.id,
    required this.elderId,
    required this.serviceType,
    required this.name,
    required this.phone,
    this.organization,
    this.visitSchedule,
    this.notes,
    this.addedByName,
  });

  final String id;
  final String elderId;
  final String serviceType;
  final String name;
  final String phone;
  final String? organization;
  final String? visitSchedule;
  final String? notes;
  final String? addedByName;

  factory CareProvider.fromJson(Map<String, dynamic> json) => CareProvider(
    id: json['id'] as String,
    elderId: json['elderId'] as String,
    serviceType: json['serviceType'] as String,
    name: json['name'] as String,
    phone: json['phone'] as String,
    organization: json['organization'] as String?,
    visitSchedule: json['visitSchedule'] as String?,
    notes: json['notes'] as String?,
    addedByName: json['addedByName'] as String?,
  );

  /// Digits for a wa.me link, only when the number is in international format (+country code):
  /// a local number can't be turned into a WhatsApp link without guessing the country.
  String? get whatsAppNumber {
    final t = phone.trim();
    if (!t.startsWith('+')) return null;
    final digits = t.replaceAll(RegExp(r'[^0-9]'), '');
    return digits.length >= 8 ? digits : null;
  }
}

/// The editable fields (add / edit form). Empty optional text clears the field on the server.
class CareProviderInput {
  const CareProviderInput({required this.serviceType, required this.name, required this.phone, this.organization = '', this.visitSchedule = '', this.notes = ''});

  final String serviceType;
  final String name;
  final String phone;
  final String organization;
  final String visitSchedule;
  final String notes;

  Map<String, dynamic> toJson() => {
    'serviceType': serviceType,
    'name': name.trim(),
    'phone': phone.trim(),
    'organization': organization.trim(),
    'visitSchedule': visitSchedule.trim(),
    'notes': notes.trim(),
  };
}
