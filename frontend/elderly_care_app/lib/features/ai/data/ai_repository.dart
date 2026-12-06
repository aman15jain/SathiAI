import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../medication_safety/domain/medication_safety_models.dart';

/// The AI-written caregiver insight for one elder, as returned by the backend.
///
/// The text is produced by the existing agentic-ai service (via Node), which grounds it in
/// the elder's own care records; the app only displays it and never computes or adds figures.
class CaregiverInsight {
  const CaregiverInsight({required this.response, required this.sources});

  final String response;
  final List<String> sources;

  factory CaregiverInsight.fromJson(Map<String, dynamic> json) =>
      CaregiverInsight(response: json['response'] as String, sources: ((json['sources'] as List?) ?? const []).cast<String>());
}

/// An answer from the medicine assistant (POST /api/ai/ask), with the knowledge-base sources it
/// used. The backend's deterministic guardrails and verified-only dosage rule apply before the app
/// ever sees it; the app only displays it.
class MedicineAnswer {
  const MedicineAnswer({required this.response, this.citations = const [], this.confidence, this.conflicts = const []});

  final String response;
  final List<SourceCitation> citations;
  final String? confidence;
  final List<String> conflicts;

  factory MedicineAnswer.fromJson(Map<String, dynamic> json) => MedicineAnswer(
    response: json['response'] as String,
    citations: ((json['citations'] as List?) ?? const []).map((c) => SourceCitation.fromInformation(c as Map<String, dynamic>)).toList(),
    confidence: json['confidence'] as String?,
    conflicts: ((json['conflicts'] as List?) ?? const []).cast<String>(),
  );
}

/// Entry points into the existing AI pipeline (Flutter → Node → agentic-ai). No AI logic
/// lives in the app.
class AiRepository {
  AiRepository(this._dio);
  final Dio _dio;

  Future<CaregiverInsight> getCaregiverInsight(String elderId) async {
    final res = await _dio.get<Map<String, dynamic>>('/api/ai/caregiver-insight', queryParameters: {'elderId': elderId});
    return CaregiverInsight.fromJson(res.data!);
  }

  /// Questions about medicines, answered from the knowledge base. A caregiver passes the linked
  /// elder's id (the backend checks the ACCEPTED family link).
  Future<MedicineAnswer> askMedicineQuestion(String query, {String? elderId, String? medicineName}) async {
    final res = await _dio.post<Map<String, dynamic>>('/api/ai/ask', data: {'query': query, 'elderId': ?elderId, 'medicineName': ?medicineName});
    return MedicineAnswer.fromJson(res.data!);
  }
}

final aiRepositoryProvider = Provider<AiRepository>((ref) => AiRepository(ref.watch(dioProvider)));
