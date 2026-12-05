import { randomUUID } from 'node:crypto';
import type {
  CareProviderRecord,
  CareProvidersRepository,
  CreateCareProviderInput,
  UpdateCareProviderInput,
} from '../../src/modules/careProviders/careProviders.types';
import type { InMemoryAuthRepository } from './inMemoryAuth';

type Stored = Omit<CareProviderRecord, 'addedByName'>;

export class InMemoryCareProvidersRepository implements CareProvidersRepository {
  readonly providers = new Map<string, Stored>();

  constructor(private readonly auth: InMemoryAuthRepository) {}

  private view(p: Stored): CareProviderRecord {
    return { ...p, addedByName: p.addedById ? (this.auth.profiles.get(p.addedById) ?? null) : null };
  }

  async listForElder(elderId: string): Promise<CareProviderRecord[]> {
    return [...this.providers.values()]
      .filter((p) => p.elderId === elderId)
      .sort((a, b) => a.serviceType.localeCompare(b.serviceType) || a.name.localeCompare(b.name))
      .map((p) => this.view(p));
  }

  async countForElder(elderId: string): Promise<number> {
    return [...this.providers.values()].filter((p) => p.elderId === elderId).length;
  }

  async findById(id: string): Promise<CareProviderRecord | null> {
    const p = this.providers.get(id);
    return p ? this.view(p) : null;
  }

  async create(input: CreateCareProviderInput): Promise<CareProviderRecord> {
    const now = new Date();
    const p: Stored = {
      id: randomUUID(),
      elderId: input.elderId,
      addedById: input.addedById,
      serviceType: input.serviceType,
      name: input.name,
      phone: input.phone,
      organization: input.organization ?? null,
      visitSchedule: input.visitSchedule ?? null,
      notes: input.notes ?? null,
      createdAt: now,
      updatedAt: now,
    };
    this.providers.set(p.id, p);
    return this.view(p);
  }

  async update(id: string, input: UpdateCareProviderInput): Promise<CareProviderRecord> {
    const p = this.providers.get(id)!;
    const next: Stored = { ...p, ...input, updatedAt: new Date() };
    this.providers.set(id, next);
    return this.view(next);
  }

  async delete(id: string): Promise<void> {
    this.providers.delete(id);
  }
}
