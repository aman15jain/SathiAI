import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/care_providers_repository.dart';
import '../domain/care_provider.dart';

/// One elder's care providers. `null` = the signed-in elder's own list. Auto-disposed so a
/// different account signing in on the same device never sees a cached list.
final careProvidersProvider = FutureProvider.autoDispose.family<List<CareProvider>, String?>(
  (ref, elderId) => ref.watch(careProvidersRepositoryProvider).list(elderId: elderId),
);
