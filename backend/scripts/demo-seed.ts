// Creates (or refreshes) the local demo accounts and their synthetic wearable data.
// Run through `npm run demo:setup` / `npm run demo:seed`, never directly against a real database.
import 'dotenv/config';
import { PrismaClient } from '@prisma/client';
import { hashPassword } from '../src/common/utils/password';
import { PrismaAuditLogger } from '../src/common/audit/auditLog';
import { PrismaWearablesRepository } from '../src/modules/wearables/wearables.repository';
import { WearablesService } from '../src/modules/wearables/wearables.service';

export const DEMO_ACCOUNTS = {
  elder: { email: 'demo.elder@sathi.local', password: 'DemoElder2026', fullName: 'Demo Elder' },
  caregiver: { email: 'demo.caregiver@sathi.local', password: 'DemoCare2026', fullName: 'Demo Caregiver' },
};

async function main() {
  const url = new URL(process.env.DATABASE_URL ?? '');
  if (process.env.WEARABLE_DEMO_MODE !== 'true' || !['localhost', '127.0.0.1', '::1'].includes(url.hostname) || process.env.NODE_ENV === 'production') {
    throw new Error('Refusing to seed: demo seeding needs WEARABLE_DEMO_MODE=true and a localhost database (never production).');
  }
  const prisma = new PrismaClient();
  try {
    const upsertUser = async (role: 'ELDER' | 'CAREGIVER', a: { email: string; password: string; fullName: string }) => {
      const existing = await prisma.user.findUnique({ where: { email: a.email } });
      if (existing) return existing;
      return prisma.user.create({
        data: {
          email: a.email,
          passwordHash: await hashPassword(a.password),
          role,
          ...(role === 'ELDER' ? { elderProfile: { create: { fullName: a.fullName } } } : { caregiverProfile: { create: { fullName: a.fullName } } }),
        },
      });
    };
    const elder = await upsertUser('ELDER', DEMO_ACCOUNTS.elder);
    const caregiver = await upsertUser('CAREGIVER', DEMO_ACCOUNTS.caregiver);

    await prisma.familyLink.upsert({
      where: { elderId_caregiverId: { elderId: elder.id, caregiverId: caregiver.id } },
      create: { elderId: elder.id, caregiverId: caregiver.id, status: 'ACCEPTED', invitedBy: caregiver.id, respondedAt: new Date() },
      update: { status: 'ACCEPTED', respondedAt: new Date() },
    });

    const service = new WearablesService({
      repo: new PrismaWearablesRepository(prisma),
      family: { assertCaregiverCanAccessElder: async () => undefined },
      audit: new PrismaAuditLogger(prisma),
      demoMode: true,
    });
    await service.setSharing(elder.id, true);
    const result = await service.demoConnect(elder.id);

    console.log('\nDemo ready (synthetic data — not real health readings):');
    console.log(`  Elder:     ${DEMO_ACCOUNTS.elder.email} / ${DEMO_ACCOUNTS.elder.password}`);
    console.log(`  Caregiver: ${DEMO_ACCOUNTS.caregiver.email} / ${DEMO_ACCOUNTS.caregiver.password}`);
    console.log(`  Demo records: ${result.inserted} new, ${result.updated} refreshed (90 days of history).`);
  } finally {
    await prisma.$disconnect();
  }
}

main().catch((err) => {
  console.error(err instanceof Error ? err.message : err);
  process.exit(1);
});
