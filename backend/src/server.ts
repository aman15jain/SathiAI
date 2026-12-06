import { createApp } from './app';
import { PrismaAuditLogger } from './common/audit/auditLog';
import { env } from './config/env';
import { logger } from './config/logger';
import { startMedicationReviewInterval } from './jobs/medicationReview';
import { startReminderSweepInterval } from './jobs/reminderSweep';
import { PrismaActivityRepository } from './modules/activity/activity.repository';
import { PrismaAuthRepository } from './modules/auth/auth.repository';
import type { JwtConfig } from './modules/auth/auth.types';
import { PrismaEmergencyRepository } from './modules/emergency/emergency.repository';
import { PrismaFamilyRepository } from './modules/family/family.repository';
import { PrismaGamesRepository } from './modules/games/games.repository';
import { PrismaMedicinesRepository } from './modules/medicines/medicines.repository';
import { PrismaNotificationsRepository } from './modules/notifications/notifications.repository';
import { FcmPushSender } from './modules/push/fcmPushSender';
import { PrismaDeviceTokenRepository } from './modules/push/deviceTokens.repository';
import { configurePush } from './modules/push/pushDispatcher';
import { DoseReminderService, startDoseReminderInterval } from './modules/reminders/doseReminder.service';
import { NotificationsService } from './modules/notifications/notifications.service';
import { DoseGenerationService } from './modules/reminders/doseGeneration.service';
import { MissedDoseService } from './modules/reminders/missedDose.service';
import { PrismaDoseRepository } from './modules/reminders/reminders.repository';
import { PrismaUsersRepository } from './modules/users/users.repository';
import { PrismaVoiceRepository } from './modules/voice/voice.repository';
import { HttpAiOrchestratorClient, sideEffectKnowledgeFrom } from './modules/ai/ai.orchestratorClient';
import { HttpSpeechClient } from './modules/voice/speech.client';
import { ClinicalReference } from './modules/medicationSafety/clinicalReference';
import { PrismaMedicationSafetyRepository } from './modules/medicationSafety/medicationSafety.repository';
import { PrismaWearablesRepository } from './modules/wearables/wearables.repository';
import { PrismaCareProvidersRepository } from './modules/careProviders/careProviders.repository';
import { PrismaFindCaregiversRepository } from './modules/findCaregivers/findCaregivers.repository';
import { BookingReminderService, startBookingReminderInterval } from './modules/findCaregivers/bookingReminder.service';
import { MedicationSafetyService } from './modules/medicationSafety/medicationSafety.service';
import { FamilyService } from './modules/family/family.service';
import { prisma } from './prisma/client';
import { HttpAiClient } from './services/aiClient';
import { PrismaCommunicationRepository } from './modules/communication/communication.repository';
import { attachCommunicationGateway } from './modules/communication/communication.gateway';
import { buildCommunicationService } from './routes';

const jwtConfig: JwtConfig = {
  accessSecret: env.JWT_SECRET,
  refreshPepper: env.JWT_REFRESH_SECRET,
  accessTtlSeconds: env.ACCESS_TOKEN_TTL_SECONDS,
  refreshTtlDays: env.REFRESH_TOKEN_TTL_DAYS,
};

const deviceTokenRepository = new PrismaDeviceTokenRepository(prisma);
if (env.FIREBASE_SERVICE_ACCOUNT_JSON.trim()) {
  try {
    configurePush(new FcmPushSender(env.FIREBASE_SERVICE_ACCOUNT_JSON), deviceTokenRepository);
    logger.info('FCM push notifications enabled');
  } catch (err) {
    logger.error({ err }, 'FIREBASE_SERVICE_ACCOUNT_JSON is invalid: push notifications disabled');
  }
} else {
  logger.warn('FIREBASE_SERVICE_ACCOUNT_JSON not set: push notifications disabled (in-app notifications still work)');
}
const familyRepository = new PrismaFamilyRepository(prisma);
const doseRepository = new PrismaDoseRepository(prisma);
const notificationsRepository = new PrismaNotificationsRepository(prisma);
const usersRepository = new PrismaUsersRepository(prisma);
const auditLogger = new PrismaAuditLogger(prisma);
const medicinesRepository = new PrismaMedicinesRepository(prisma);
const medicationSafetyRepository = new PrismaMedicationSafetyRepository(prisma);
const aiOrchestratorClient = new HttpAiOrchestratorClient();
const speechClient = new HttpSpeechClient();
const communicationRepository = new PrismaCommunicationRepository(prisma);
// Shared by the REST routes and the Socket.IO gateway (call signalling, live messages).
const wearablesRepository = new PrismaWearablesRepository(prisma);
const findCaregiversRepository = new PrismaFindCaregiversRepository(prisma);
const communicationService = buildCommunicationService({
  communicationRepository,
  usersRepository,
  familyRepository,
  notificationsRepository,
  doseRepository,
  medicinesRepository,
  medicationSafetyRepository,
  wearablesRepository,
  wearableDemoMode: env.wearableDemoMode,
  auditLogger,
  jwt: jwtConfig,
});
// Fails fast on an invalid reference file: the safety engine must never run on data it can't trust.
const clinicalReference = ClinicalReference.fromFile(env.CLINICAL_REFERENCE_PATH);
logger.info({ verifiedIngredients: clinicalReference.verifiedIngredientCount, interactionData: clinicalReference.hasAnyInteractionData() }, 'clinical reference loaded');

const app = createApp({
  deviceTokenRepository,
  pingDatabase: () => prisma.$queryRaw`SELECT 1`,
  ai: new HttpAiClient(),
  authRepository: new PrismaAuthRepository(prisma),
  usersRepository,
  familyRepository,
  medicinesRepository,
  doseRepository,
  notificationsRepository,
  gamesRepository: new PrismaGamesRepository(prisma),
  activityRepository: new PrismaActivityRepository(prisma),
  emergencyRepository: new PrismaEmergencyRepository(prisma),
  voiceRepository: new PrismaVoiceRepository(prisma),
  aiOrchestratorClient,
  speechClient,
  medicationSafetyRepository,
  clinicalReference,
  wearablesRepository,
  wearableDemoMode: env.wearableDemoMode,
  careProvidersRepository: new PrismaCareProvidersRepository(prisma),
  findCaregiversRepository,
  communicationRepository,
  communicationService,
  iceConfig: env.iceConfig,
  internalApiKey: env.AI_SERVICE_API_KEY,
  auditLogger,
  jwt: jwtConfig,
  reminderConfig: {
    generationDaysAhead: env.DOSE_GENERATION_DAYS_AHEAD,
    missedDoseGraceMinutes: env.MISSED_DOSE_GRACE_MINUTES,
  },
});

const server = app.listen(env.PORT, () => logger.info({ port: env.PORT, wearableDemoMode: env.wearableDemoMode }, 'backend listening'));
const io = attachCommunicationGateway(server, communicationService, env.JWT_SECRET, env.corsOrigins);
if (env.wearableDemoMode) logger.warn('WEARABLE_DEMO_MODE is ON: wearable screens show synthetic demo data, real wearable sync is disabled.');
// Guards against a connection that opens but never finishes sending headers/a request
// (e.g. a slow-loris-style client) from holding a socket open indefinitely. headersTimeout
// must stay below requestTimeout per Node's own documented constraint.
server.headersTimeout = 30_000;
server.requestTimeout = 60_000;

// Real, working reminder engine: generates upcoming doses and flags overdue ones as missed.
// A multi-instance production deployment should move this to a proper job runner so only
// one instance runs it — see docs/architecture.md.
const doseGeneration = new DoseGenerationService(doseRepository, env.DOSE_GENERATION_DAYS_AHEAD);
const jobNotifications = new NotificationsService(notificationsRepository);
// Phase 13: the same deterministic safety engine the API uses, for background monitoring.
const medicationSafety = new MedicationSafetyService({
  repo: medicationSafetyRepository,
  medicines: medicinesRepository,
  doses: doseRepository,
  caregivers: familyRepository,
  family: new FamilyService(familyRepository, auditLogger),
  notifications: jobNotifications,
  audit: auditLogger,
  reference: clinicalReference,
  knowledge: sideEffectKnowledgeFrom(aiOrchestratorClient),
});
const missedDose = new MissedDoseService(
  doseRepository,
  familyRepository,
  usersRepository,
  jobNotifications,
  auditLogger,
  env.MISSED_DOSE_GRACE_MINUTES,
  medicationSafety,
);
const reminderSweepTimer = startReminderSweepInterval(doseGeneration, missedDose, env.REMINDER_SWEEP_INTERVAL_MINUTES);
const doseReminder = new DoseReminderService(
  doseRepository,
  async (medicineId) => (await prisma.medicine.findUnique({ where: { id: medicineId }, select: { name: true } }))?.name ?? null,
  env.MISSED_DOSE_GRACE_MINUTES,
);
const doseReminderTimer = startDoseReminderInterval(doseReminder, env.DOSE_REMINDER_INTERVAL_SECONDS);
// Find Caregivers: "your care visit starts in 30 minutes" (elder, booker and professional).
const bookingReminderTimer = startBookingReminderInterval(new BookingReminderService(findCaregiversRepository, jobNotifications), env.DOSE_REMINDER_INTERVAL_SECONDS);
const medicationReviewTimer = startMedicationReviewInterval(medicationSafety, env.MEDICATION_REVIEW_INTERVAL_HOURS);

function shutdown(signal: string) {
  logger.info({ signal }, 'shutting down');
  clearInterval(reminderSweepTimer);
  clearInterval(medicationReviewTimer);
  clearInterval(doseReminderTimer);
  clearInterval(bookingReminderTimer);
  void io.close();
  server.close(() => {
    void prisma.$disconnect().finally(() => process.exit(0));
  });
  setTimeout(() => process.exit(1), 10_000).unref();
}
process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
