// Creates (or refreshes) the local demo accounts, their synthetic wearable data, and demo
// medicines with today's doses for the voice assistant demo (docs/voice-assistant.md).
// Run through `npm run demo:setup` / `npm run demo:seed`, never directly against a real database.
import 'dotenv/config';
import { PrismaClient } from '@prisma/client';
import { hashPassword } from '../src/common/utils/password';
import { PrismaAuditLogger } from '../src/common/audit/auditLog';
import { PrismaWearablesRepository } from '../src/modules/wearables/wearables.repository';
import { WearablesService } from '../src/modules/wearables/wearables.service';
import { PrismaDoseRepository } from '../src/modules/reminders/reminders.repository';
import { DoseGenerationService } from '../src/modules/reminders/doseGeneration.service';
import { startOfDay } from '../src/common/utils/dateRange';

/** Every demo medicine says so, in its name and instructions: it is never a real prescription. */
const DEMO_LABEL = 'DEMO DATA: synthetic medicine for the local demo, not a real prescription.';
/** Times are stored as UTC clock times, like every schedule in the app (02:30 UTC = 08:00 IST). */
const DEMO_MEDICINES = [
  { name: 'Amlodipine (Demo)', dosage: '1 tablet', genericName: 'amlodipine', doseUnit: 'tablet', times: ['02:30'] },
  { name: 'Metformin (Demo)', dosage: '1 tablet', genericName: 'metformin', doseUnit: 'tablet', times: ['02:30', '14:30'] },
  { name: 'Vitamin D3 (Demo)', dosage: '1 capsule', genericName: 'cholecalciferol', doseUnit: 'capsule', times: ['07:30'] },
];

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

    // Demo medicines and doses: medicines are created once, doses are generated idempotently.
    const generator = new DoseGenerationService(new PrismaDoseRepository(prisma), 2);
    const today = startOfDay(new Date());
    let medicinesCreated = 0;
    for (const m of DEMO_MEDICINES) {
      let medicine = await prisma.medicine.findFirst({ where: { elderId: elder.id, name: m.name } });
      if (!medicine) {
        medicine = await prisma.medicine.create({
          data: { elderId: elder.id, name: m.name, dosage: m.dosage, genericName: m.genericName, doseUnit: m.doseUnit, unitsPerDose: 1, instructions: DEMO_LABEL },
        });
        medicinesCreated++;
      }
      let schedule = await prisma.medicineSchedule.findFirst({ where: { medicineId: medicine.id, isActive: true } });
      if (!schedule) {
        schedule = await prisma.medicineSchedule.create({
          data: { medicineId: medicine.id, elderId: elder.id, timesOfDay: m.times, daysOfWeek: [], startDate: today },
        });
      }
      await generator.generateForSchedule(schedule, 2, today);
    }
    // One of today's past doses is already taken, so "did I take my medicine?" has a mixed answer.
    const firstDose = await prisma.medicineDose.findFirst({
      where: { elderId: elder.id, scheduledFor: { gte: today, lte: new Date() }, status: 'SCHEDULED' },
      orderBy: { scheduledFor: 'asc' },
    });
    if (firstDose) await prisma.medicineDose.update({ where: { id: firstDose.id }, data: { status: 'TAKEN', respondedAt: new Date() } });

    console.log('\nDemo ready (synthetic data — not real health readings):');
    console.log(`  Elder:     ${DEMO_ACCOUNTS.elder.email} / ${DEMO_ACCOUNTS.elder.password}`);
    console.log(`  Caregiver: ${DEMO_ACCOUNTS.caregiver.email} / ${DEMO_ACCOUNTS.caregiver.password}`);
    console.log(`  Demo records: ${result.inserted} new, ${result.updated} refreshed (90 days of history).`);
    console.log(`  Demo medicines: ${medicinesCreated} new (${DEMO_MEDICINES.length} in total, each named "(Demo)").`);
    console.log('  Voice and calls: sign in as the elder and the caregiver in two browsers (docs/communication.md).');
  } finally {
    await prisma.$disconnect();
  }
}

main().catch((err) => {
  console.error(err instanceof Error ? err.message : err);
  process.exit(1);
});
