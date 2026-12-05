import type { CareServiceType } from '@prisma/client';

export type { CareServiceType };

/** Find Care (Phase 15): a professional the family already uses. Never a SathiAI listing. */
export interface CareProviderRecord {
  id: string;
  elderId: string;
  addedById: string | null;
  /** The caregiver who added it, for "Added by …"; null if that account was deleted. */
  addedByName: string | null;
  serviceType: CareServiceType;
  name: string;
  phone: string;
  organization: string | null;
  visitSchedule: string | null;
  notes: string | null;
  createdAt: Date;
  updatedAt: Date;
}

export interface CreateCareProviderInput {
  elderId: string;
  addedById: string;
  serviceType: CareServiceType;
  name: string;
  phone: string;
  organization?: string | null;
  visitSchedule?: string | null;
  notes?: string | null;
}

export interface UpdateCareProviderInput {
  serviceType?: CareServiceType;
  name?: string;
  phone?: string;
  organization?: string | null;
  visitSchedule?: string | null;
  notes?: string | null;
}

export interface CareProvidersRepository {
  listForElder(elderId: string): Promise<CareProviderRecord[]>;
  countForElder(elderId: string): Promise<number>;
  findById(id: string): Promise<CareProviderRecord | null>;
  create(input: CreateCareProviderInput): Promise<CareProviderRecord>;
  update(id: string, input: UpdateCareProviderInput): Promise<CareProviderRecord>;
  delete(id: string): Promise<void>;
}
