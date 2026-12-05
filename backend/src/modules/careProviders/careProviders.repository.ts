import type { Prisma, PrismaClient } from '@prisma/client';
import type { CareProviderRecord, CareProvidersRepository, CreateCareProviderInput, UpdateCareProviderInput } from './careProviders.types';

const include = { addedBy: { select: { caregiverProfile: { select: { fullName: true } } } } } satisfies Prisma.CareProviderInclude;
type Row = Prisma.CareProviderGetPayload<{ include: typeof include }>;

function toRecord(row: Row): CareProviderRecord {
  const { addedBy, ...rest } = row;
  return { ...rest, addedByName: addedBy?.caregiverProfile?.fullName ?? null };
}

export class PrismaCareProvidersRepository implements CareProvidersRepository {
  constructor(private readonly prisma: PrismaClient) {}

  async listForElder(elderId: string): Promise<CareProviderRecord[]> {
    const rows = await this.prisma.careProvider.findMany({ where: { elderId }, include, orderBy: [{ serviceType: 'asc' }, { name: 'asc' }] });
    return rows.map(toRecord);
  }

  countForElder(elderId: string): Promise<number> {
    return this.prisma.careProvider.count({ where: { elderId } });
  }

  async findById(id: string): Promise<CareProviderRecord | null> {
    const row = await this.prisma.careProvider.findUnique({ where: { id }, include });
    return row ? toRecord(row) : null;
  }

  async create(input: CreateCareProviderInput): Promise<CareProviderRecord> {
    return toRecord(await this.prisma.careProvider.create({ data: input, include }));
  }

  async update(id: string, input: UpdateCareProviderInput): Promise<CareProviderRecord> {
    return toRecord(await this.prisma.careProvider.update({ where: { id }, data: input, include }));
  }

  async delete(id: string): Promise<void> {
    await this.prisma.careProvider.delete({ where: { id } });
  }
}
