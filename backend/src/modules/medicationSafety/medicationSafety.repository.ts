import type { ConcernStatus, PrismaClient } from '@prisma/client';
import type {
  AllergyRecord,
  ConcernRecord,
  CreateConcernInput,
  CreateSafetyCheckInput,
  CreateSideEffectReportInput,
  HealthProfileInput,
  HealthProfileRecord,
  MedicationSafetyRepository,
  SafetyCheckRecord,
  SideEffectReportRecord,
  UpdateConcernInput,
} from './medicationSafety.types';

export class PrismaMedicationSafetyRepository implements MedicationSafetyRepository {
  constructor(private readonly prisma: PrismaClient) {}

  getHealthProfile(elderId: string): Promise<HealthProfileRecord | null> {
    return this.prisma.elderHealthProfile.findUnique({ where: { elderId } });
  }

  upsertHealthProfile(elderId: string, input: HealthProfileInput): Promise<HealthProfileRecord> {
    return this.prisma.elderHealthProfile.upsert({ where: { elderId }, create: { elderId, ...input }, update: input });
  }

  listAllergies(elderId: string): Promise<AllergyRecord[]> {
    return this.prisma.elderAllergy.findMany({ where: { elderId }, orderBy: { createdAt: 'asc' } });
  }

  addAllergy(input: { elderId: string; substance: string; normalizedSubstance: string; reaction: string | null }): Promise<AllergyRecord> {
    return this.prisma.elderAllergy.create({ data: input });
  }

  findAllergy(id: string): Promise<AllergyRecord | null> {
    return this.prisma.elderAllergy.findUnique({ where: { id } });
  }

  async deleteAllergy(id: string): Promise<void> {
    await this.prisma.elderAllergy.delete({ where: { id } });
  }

  listConcerns(elderId: string, statuses?: ConcernStatus[]): Promise<ConcernRecord[]> {
    return this.prisma.medicationConcern.findMany({
      where: { elderId, ...(statuses ? { status: { in: statuses } } : {}) },
      orderBy: [{ lastDetectedAt: 'desc' }],
    });
  }

  findConcernById(id: string): Promise<ConcernRecord | null> {
    return this.prisma.medicationConcern.findUnique({ where: { id } });
  }

  findLatestConcernByFingerprint(elderId: string, fingerprint: string): Promise<ConcernRecord | null> {
    return this.prisma.medicationConcern.findFirst({ where: { elderId, fingerprint }, orderBy: { createdAt: 'desc' } });
  }

  createConcern(input: CreateConcernInput): Promise<ConcernRecord> {
    const { detectedAt, ...rest } = input;
    return this.prisma.medicationConcern.create({ data: { ...rest, firstDetectedAt: detectedAt, lastDetectedAt: detectedAt } });
  }

  updateConcern(id: string, input: UpdateConcernInput): Promise<ConcernRecord> {
    return this.prisma.medicationConcern.update({ where: { id }, data: input });
  }

  createSafetyCheck(input: CreateSafetyCheckInput): Promise<SafetyCheckRecord> {
    return this.prisma.medicationSafetyCheck.create({ data: input });
  }

  listSafetyChecks(elderId: string, from: Date, to: Date): Promise<SafetyCheckRecord[]> {
    return this.prisma.medicationSafetyCheck.findMany({
      where: { elderId, createdAt: { gte: from, lte: to } },
      orderBy: { createdAt: 'desc' },
      take: 200,
    });
  }

  findLatestSafetyCheck(elderId: string): Promise<SafetyCheckRecord | null> {
    return this.prisma.medicationSafetyCheck.findFirst({ where: { elderId }, orderBy: { createdAt: 'desc' } });
  }

  createSideEffectReport(input: CreateSideEffectReportInput): Promise<SideEffectReportRecord> {
    return this.prisma.sideEffectReport.create({ data: input });
  }

  listSideEffectReports(elderId: string, from: Date, to: Date): Promise<SideEffectReportRecord[]> {
    return this.prisma.sideEffectReport.findMany({
      where: { elderId, createdAt: { gte: from, lte: to } },
      orderBy: { createdAt: 'desc' },
    });
  }

  async listElderIdsWithActiveMedicines(): Promise<string[]> {
    const rows = await this.prisma.medicine.findMany({ where: { isActive: true }, select: { elderId: true }, distinct: ['elderId'] });
    return rows.map((r) => r.elderId);
  }
}
