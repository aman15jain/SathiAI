import type { FamilyAccessCheck } from '../../common/access/elderScope';
import type { AuditLogger } from '../../common/audit/auditLog';
import { AppError } from '../../common/errors/AppError';
import type { CareProviderRecord, CareProvidersRepository, CareServiceType, UpdateCareProviderInput } from './careProviders.types';

/** Keeps one elder's list a sensible size; it is a phone book, not a directory. */
export const MAX_CARE_PROVIDERS_PER_ELDER = 50;

/**
 * Find Care (Phase 15). SathiAI does not list, rate, price, verify or book professionals:
 * this is the family's own record of the people they already use, so it never shows
 * anything the family didn't type in. Linked caregivers (ACCEPTED link) manage the list;
 * the elder sees it read-only. Calls are placed on-device from the stored number.
 */
export class CareProvidersService {
  constructor(
    private readonly repo: CareProvidersRepository,
    private readonly family: FamilyAccessCheck,
    private readonly audit: AuditLogger,
  ) {}

  list(elderId: string): Promise<CareProviderRecord[]> {
    return this.repo.listForElder(elderId);
  }

  async create(
    caregiverId: string,
    input: {
      elderId: string;
      serviceType: CareServiceType;
      name: string;
      phone: string;
      organization?: string | null;
      visitSchedule?: string | null;
      notes?: string | null;
    },
  ): Promise<CareProviderRecord> {
    await this.family.assertCaregiverCanAccessElder(caregiverId, input.elderId);
    if ((await this.repo.countForElder(input.elderId)) >= MAX_CARE_PROVIDERS_PER_ELDER) {
      throw AppError.conflict(`A loved one can have at most ${MAX_CARE_PROVIDERS_PER_ELDER} care providers`);
    }
    const provider = await this.repo.create({ ...input, addedById: caregiverId });
    await this.audit.log({
      actorId: caregiverId,
      action: 'CARE_PROVIDER_ADDED',
      targetType: 'CareProvider',
      targetId: provider.id,
      metadata: { elderId: provider.elderId, serviceType: provider.serviceType },
    });
    return provider;
  }

  async update(caregiverId: string, id: string, input: UpdateCareProviderInput): Promise<CareProviderRecord> {
    const existing = await this.getAccessible(caregiverId, id);
    const provider = await this.repo.update(id, input);
    await this.audit.log({
      actorId: caregiverId,
      action: 'CARE_PROVIDER_UPDATED',
      targetType: 'CareProvider',
      targetId: id,
      metadata: { elderId: existing.elderId, fields: Object.keys(input) },
    });
    return provider;
  }

  async remove(caregiverId: string, id: string): Promise<void> {
    const existing = await this.getAccessible(caregiverId, id);
    await this.repo.delete(id);
    await this.audit.log({ actorId: caregiverId, action: 'CARE_PROVIDER_REMOVED', targetType: 'CareProvider', targetId: id, metadata: { elderId: existing.elderId } });
  }

  /** A provider of an elder this caregiver can't access is reported as missing, not forbidden. */
  private async getAccessible(caregiverId: string, id: string): Promise<CareProviderRecord> {
    const provider = await this.repo.findById(id);
    if (!provider) throw AppError.notFound('Care provider not found');
    try {
      await this.family.assertCaregiverCanAccessElder(caregiverId, provider.elderId);
    } catch {
      throw AppError.notFound('Care provider not found');
    }
    return provider;
  }
}
