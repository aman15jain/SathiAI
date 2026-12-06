import { Router } from 'express';
import type { AuditLogger } from '../common/audit/auditLog';
import { ActivityController } from '../modules/activity/activity.controller';
import { activityRoutes } from '../modules/activity/activity.routes';
import { ActivityService } from '../modules/activity/activity.service';
import type { ActivityRepository } from '../modules/activity/activity.types';
import { AdherenceController } from '../modules/adherence/adherence.controller';
import { adherenceRoutes } from '../modules/adherence/adherence.routes';
import { AdherenceService } from '../modules/adherence/adherence.service';
import { AuthController } from '../modules/auth/auth.controller';
import { authRoutes } from '../modules/auth/auth.routes';
import { AuthService } from '../modules/auth/auth.service';
import type { AuthRepository, JwtConfig } from '../modules/auth/auth.types';
import { FamilyController } from '../modules/family/family.controller';
import { familyRoutes } from '../modules/family/family.routes';
import { FamilyService } from '../modules/family/family.service';
import type { FamilyRepository } from '../modules/family/family.types';
import { EmergencyContactsController } from '../modules/emergency/emergencyContacts.controller';
import { emergencyContactsRoutes } from '../modules/emergency/emergencyContacts.routes';
import { EmergencyEventsController } from '../modules/emergency/emergencyEvents.controller';
import { emergencyEventsRoutes } from '../modules/emergency/emergencyEvents.routes';
import { EmergencyService } from '../modules/emergency/emergency.service';
import type { EmergencyRepository } from '../modules/emergency/emergency.types';
import { GamesController } from '../modules/games/games.controller';
import { gamesRoutes } from '../modules/games/games.routes';
import { GamesService } from '../modules/games/games.service';
import type { GamesRepository } from '../modules/games/games.types';
import { HealthController } from '../modules/health/health.controller';
import { healthRoutes } from '../modules/health/health.routes';
import { HealthService, type HealthDeps } from '../modules/health/health.service';
import { MedicineSchedulesController } from '../modules/medicines/medicineSchedules.controller';
import { medicineSchedulesRoutes } from '../modules/medicines/medicineSchedules.routes';
import { MedicinesController } from '../modules/medicines/medicines.controller';
import { medicinesRoutes } from '../modules/medicines/medicines.routes';
import { MedicinesService } from '../modules/medicines/medicines.service';
import type { MedicinesRepository } from '../modules/medicines/medicines.types';
import { NotificationsController } from '../modules/notifications/notifications.controller';
import { notificationsRoutes } from '../modules/notifications/notifications.routes';
import { deviceTokenRoutes } from '../modules/push/deviceTokens.routes';
import type { DeviceTokenRepository } from '../modules/push/push.types';
import { NotificationsService } from '../modules/notifications/notifications.service';
import type { NotificationsRepository } from '../modules/notifications/notifications.types';
import { RemindersController } from '../modules/reminders/reminders.controller';
import { remindersRoutes } from '../modules/reminders/reminders.routes';
import { RemindersService } from '../modules/reminders/reminders.service';
import type { DoseRepository } from '../modules/reminders/reminders.types';
import { UsersController } from '../modules/users/users.controller';
import { usersRoutes } from '../modules/users/users.routes';
import { UsersService } from '../modules/users/users.service';
import type { UsersRepository } from '../modules/users/users.types';
import { DoseGenerationService } from '../modules/reminders/doseGeneration.service';
import { VoiceController } from '../modules/voice/voice.controller';
import type { SpeechClient } from '../modules/voice/speech.client';
import { voiceRoutes } from '../modules/voice/voice.routes';
import { VoiceService } from '../modules/voice/voice.service';
import type { VoiceRepository } from '../modules/voice/voice.types';
import { AiController } from '../modules/ai/ai.controller';
import { aiRoutes } from '../modules/ai/ai.routes';
import { AiService } from '../modules/ai/ai.service';
import type { AiOrchestratorClient } from '../modules/ai/ai.types';
import { InternalController } from '../modules/internal/internal.controller';
import { internalRoutes } from '../modules/internal/internal.routes';
import { InternalContextService } from '../modules/internal/internalContext.service';
import { CaregiverDashboardController } from '../modules/dashboard/caregiverDashboard.controller';
import { caregiverDashboardRoutes } from '../modules/dashboard/caregiverDashboard.routes';
import { CaregiverDashboardService } from '../modules/dashboard/caregiverDashboard.service';
import { sideEffectKnowledgeFrom } from '../modules/ai/ai.orchestratorClient';
import type { ClinicalReference } from '../modules/medicationSafety/clinicalReference';
import { MedicationSafetyController } from '../modules/medicationSafety/medicationSafety.controller';
import { medicationSafetyRoutes } from '../modules/medicationSafety/medicationSafety.routes';
import { MedicationSafetyService } from '../modules/medicationSafety/medicationSafety.service';
import type { MedicationSafetyRepository } from '../modules/medicationSafety/medicationSafety.types';
import { HealthTrackerController } from '../modules/healthTracker/healthTracker.controller';
import { healthTrackerRoutes } from '../modules/healthTracker/healthTracker.routes';
import { HealthTrackerService } from '../modules/healthTracker/healthTracker.service';
import { WearablesController } from '../modules/wearables/wearables.controller';
import { wearablesRoutes } from '../modules/wearables/wearables.routes';
import { WearablesService } from '../modules/wearables/wearables.service';
import type { WearablesRepository } from '../modules/wearables/wearables.types';
import { CareProvidersController } from '../modules/careProviders/careProviders.controller';
import { careProvidersRoutes } from '../modules/careProviders/careProviders.routes';
import { CareProvidersService } from '../modules/careProviders/careProviders.service';
import type { CareProvidersRepository } from '../modules/careProviders/careProviders.types';
import { FindCaregiversController } from '../modules/findCaregivers/findCaregivers.controller';
import { careBookingsRoutes, professionalsRoutes } from '../modules/findCaregivers/findCaregivers.routes';
import { FindCaregiversService } from '../modules/findCaregivers/findCaregivers.service';
import type { FindCaregiversRepository } from '../modules/findCaregivers/findCaregivers.types';
import { AttachmentSigner } from '../modules/communication/communication.attachments';
import { buildCardSources } from '../modules/communication/communication.cards';
import { CommunicationController } from '../modules/communication/communication.controller';
import { communicationRoutes } from '../modules/communication/communication.routes';
import { CommunicationService } from '../modules/communication/communication.service';
import type { CommunicationRepository } from '../modules/communication/communication.types';
import type { IceConfig } from '../modules/communication/iceServers';
import { ConversationStore } from '../modules/voice/assistant/conversationStore';
import { VoiceAssistantService } from '../modules/voice/assistant/voiceAssistant.service';

export type { JwtConfig };

export interface ReminderConfig {
  generationDaysAhead: number;
  missedDoseGraceMinutes: number;
}

export interface AppDeps extends HealthDeps {
  authRepository: AuthRepository;
  usersRepository: UsersRepository;
  familyRepository: FamilyRepository;
  medicinesRepository: MedicinesRepository;
  doseRepository: DoseRepository;
  notificationsRepository: NotificationsRepository;
  gamesRepository: GamesRepository;
  activityRepository: ActivityRepository;
  emergencyRepository: EmergencyRepository;
  voiceRepository: VoiceRepository;
  auditLogger: AuditLogger;
  jwt: JwtConfig;
  reminderConfig: ReminderConfig;
  aiOrchestratorClient: AiOrchestratorClient;
  /** Cloud speech; without it the app uses the phone's own speech engines. */
  speechClient?: SpeechClient;
  /** Shared secret the agentic-ai service presents on /internal/* calls — see common/middleware/internalAuth.ts. */
  internalApiKey: string;
  /** Phase 13: medication safety monitoring. */
  medicationSafetyRepository: MedicationSafetyRepository;
  /** Phase 13: verified clinical reference data (see modules/medicationSafety/clinicalReference.ts). */
  clinicalReference: ClinicalReference;
  /** Phase 14: wearable health data. */
  wearablesRepository: WearablesRepository;
  /** WEARABLE_DEMO_MODE (never true in production — see config/env.ts). */
  wearableDemoMode: boolean;
  /** Phase 15: Find Care — the family's own care providers. */
  careProvidersRepository: CareProvidersRepository;
  /** Find Caregivers: professional listings, bookings, reviews and favourites. */
  findCaregiversRepository: FindCaregiversRepository;
  /** Phase 16: family messages and call metadata. */
  communicationRepository: CommunicationRepository;
  /** Built by server.ts so the Socket.IO gateway shares it; built here when absent (REST-only tests). */
  communicationService?: CommunicationService;
  iceConfig?: IceConfig;
  /** FCM device tokens. Optional so REST-only tests need not provide it. */
  deviceTokenRepository?: DeviceTokenRepository;
}

const NO_ICE: IceConfig = { stunUrls: '', turnUrls: '', turnUsername: '', turnCredential: '', turnSecret: '' };

/** What buildCommunicationService needs from AppDeps. */
export type CommunicationServiceDeps = Pick<
  AppDeps,
  | 'communicationRepository'
  | 'usersRepository'
  | 'familyRepository'
  | 'notificationsRepository'
  | 'doseRepository'
  | 'medicinesRepository'
  | 'medicationSafetyRepository'
  | 'wearablesRepository'
  | 'wearableDemoMode'
  | 'auditLogger'
  | 'jwt'
>;

/** The one place the communication service is created from AppDeps. */
export function buildCommunicationService(deps: CommunicationServiceDeps): CommunicationService {
  const wearables = new WearablesService({
    repo: deps.wearablesRepository,
    family: new FamilyService(deps.familyRepository, deps.auditLogger),
    audit: deps.auditLogger,
    demoMode: deps.wearableDemoMode,
  });
  return new CommunicationService({
    repo: deps.communicationRepository,
    family: deps.familyRepository,
    notifications: new NotificationsService(deps.notificationsRepository),
    signer: new AttachmentSigner(deps.jwt.accessSecret),
    photos: deps.usersRepository,
    cards: buildCardSources({
      doses: deps.doseRepository,
      medicines: deps.medicinesRepository,
      safety: deps.medicationSafetyRepository,
      wearablesRepo: deps.wearablesRepository,
      wearables,
    }),
  });
}

/** Mounts /health and every /api/* module router. */
export function buildRoutes(deps: AppDeps): Router {
  const router = Router();

  router.use('/health', healthRoutes(new HealthController(new HealthService(deps))));

  const authService = new AuthService(deps.authRepository, deps.auditLogger, deps.jwt);
  const usersService = new UsersService(deps.usersRepository, deps.auditLogger);
  const familyService = new FamilyService(deps.familyRepository, deps.auditLogger);
  const notificationsService = new NotificationsService(deps.notificationsRepository);
  const wearablesService = new WearablesService({
    repo: deps.wearablesRepository,
    family: familyService,
    audit: deps.auditLogger,
    demoMode: deps.wearableDemoMode,
  });
  const medicationSafetyService = new MedicationSafetyService({
    repo: deps.medicationSafetyRepository,
    medicines: deps.medicinesRepository,
    doses: deps.doseRepository,
    caregivers: deps.familyRepository,
    family: familyService,
    notifications: notificationsService,
    audit: deps.auditLogger,
    reference: deps.clinicalReference,
    knowledge: sideEffectKnowledgeFrom(deps.aiOrchestratorClient),
    wearables: wearablesService,
  });
  const doseGenerator = new DoseGenerationService(deps.doseRepository, deps.reminderConfig.generationDaysAhead);
  const medicinesService = new MedicinesService(
    deps.medicinesRepository,
    doseGenerator,
    deps.doseRepository,
    deps.auditLogger,
    deps.reminderConfig.generationDaysAhead,
    medicationSafetyService,
  );
  const remindersService = new RemindersService(deps.doseRepository);
  const adherenceService = new AdherenceService(
    deps.doseRepository,
    deps.auditLogger,
    deps.reminderConfig.missedDoseGraceMinutes,
    undefined,
    medicationSafetyService,
  );
  const gamesService = new GamesService(deps.gamesRepository);
  const activityService = new ActivityService(deps.activityRepository);
  const emergencyService = new EmergencyService(
    deps.emergencyRepository,
    familyService,
    deps.familyRepository,
    notificationsService,
    deps.auditLogger,
  );
  const voiceService = new VoiceService(
    deps.voiceRepository,
    deps.doseRepository,
    deps.medicinesRepository,
    activityService,
    deps.emergencyRepository,
    deps.aiOrchestratorClient,
    medicationSafetyService,
    wearablesService,
  );
  const communicationService = deps.communicationService ?? buildCommunicationService(deps);
  const healthTrackerService = new HealthTrackerService({
    repo: deps.wearablesRepository,
    family: familyService,
    audit: deps.auditLogger,
    people: { profile: (userId) => deps.usersRepository.getFullProfile(userId) },
    birthDates: { dateOfBirth: async (elderId) => (await deps.medicationSafetyRepository.getHealthProfile(elderId))?.dateOfBirth ?? null },
    demoMode: deps.wearableDemoMode,
    ensureDemoData: (elderId) => wearablesService.ensureDemoData(elderId),
  });
  const findCaregiversService = new FindCaregiversService({
    repo: deps.findCaregiversRepository,
    family: deps.familyRepository,
    access: familyService,
    photos: deps.usersRepository,
    notifications: notificationsService,
    audit: deps.auditLogger,
  });
  const voiceAssistant = new VoiceAssistantService({
    conversations: new ConversationStore(),
    voiceRepo: deps.voiceRepository,
    doses: deps.doseRepository,
    medicines: deps.medicinesRepository,
    adherence: adherenceService,
    activity: activityService,
    games: deps.gamesRepository,
    emergency: deps.emergencyRepository,
    family: familyService,
    users: usersService,
    communication: communicationService,
    audit: deps.auditLogger,
    missedAfterMinutes: deps.reminderConfig.missedDoseGraceMinutes,
    safety: medicationSafetyService,
    health: wearablesService,
    tracker: healthTrackerService,
    bookings: findCaregiversService,
    ai: deps.aiOrchestratorClient,
  });
  const aiService = new AiService(deps.aiOrchestratorClient);
  const internalContextService = new InternalContextService(
    deps.medicinesRepository,
    deps.doseRepository,
    activityService,
    deps.emergencyRepository,
    medicationSafetyService,
  );
  const caregiverDashboardService = new CaregiverDashboardService(familyService, internalContextService);

  router.use('/api/auth', authRoutes(new AuthController(authService)));
  router.use('/api/users', usersRoutes(new UsersController(usersService), deps.jwt.accessSecret));
  router.use('/api/family/links', familyRoutes(new FamilyController(familyService), deps.jwt.accessSecret));
  router.use('/api/medicines', medicinesRoutes(new MedicinesController(medicinesService, familyService), deps.jwt.accessSecret));
  router.use(
    '/api/medicine-schedules',
    medicineSchedulesRoutes(new MedicineSchedulesController(medicinesService, familyService), deps.jwt.accessSecret),
  );
  router.use('/api/doses', remindersRoutes(new RemindersController(remindersService, familyService), deps.jwt.accessSecret));
  router.use('/api/adherence', adherenceRoutes(new AdherenceController(adherenceService, familyService), deps.jwt.accessSecret));
  if (deps.deviceTokenRepository) router.use('/api/notifications/devices', deviceTokenRoutes(deps.deviceTokenRepository, deps.jwt.accessSecret));
  router.use('/api/notifications', notificationsRoutes(new NotificationsController(notificationsService), deps.jwt.accessSecret));
  router.use('/api/games', gamesRoutes(new GamesController(gamesService, familyService), deps.jwt.accessSecret));
  router.use('/api/activity', activityRoutes(new ActivityController(activityService, familyService), deps.jwt.accessSecret));
  router.use(
    '/api/emergency/contacts',
    emergencyContactsRoutes(new EmergencyContactsController(emergencyService, familyService), deps.jwt.accessSecret),
  );
  router.use('/api/emergency', emergencyEventsRoutes(new EmergencyEventsController(emergencyService, familyService), deps.jwt.accessSecret));
  router.use('/api/voice', voiceRoutes(new VoiceController(voiceService, familyService, voiceAssistant), deps.jwt.accessSecret, deps.speechClient));
  router.use(
    '/api/communication',
    communicationRoutes(new CommunicationController(communicationService, deps.iceConfig ?? NO_ICE), deps.jwt.accessSecret),
  );
  router.use('/api/ai', aiRoutes(new AiController(aiService, familyService, medicationSafetyService), deps.jwt.accessSecret));
  router.use('/internal', internalRoutes(new InternalController(internalContextService), deps.internalApiKey));
  router.use(
    '/api/medication-safety',
    medicationSafetyRoutes(new MedicationSafetyController(medicationSafetyService, aiService, familyService), deps.jwt.accessSecret),
  );
  router.use('/api/wearables', wearablesRoutes(new WearablesController(wearablesService), deps.jwt.accessSecret, deps.wearableDemoMode));
  router.use('/api/health-tracker', healthTrackerRoutes(new HealthTrackerController(healthTrackerService), deps.jwt.accessSecret));
  router.use(
    '/api/care-providers',
    careProvidersRoutes(
      new CareProvidersController(new CareProvidersService(deps.careProvidersRepository, familyService, deps.auditLogger), familyService),
      deps.jwt.accessSecret,
    ),
  );
  const findCaregiversController = new FindCaregiversController(findCaregiversService);
  router.use('/api/professionals', professionalsRoutes(findCaregiversController, deps.jwt.accessSecret));
  router.use('/api/care-bookings', careBookingsRoutes(findCaregiversController, deps.jwt.accessSecret));
  router.use(
    '/api/family/dashboard',
    caregiverDashboardRoutes(new CaregiverDashboardController(caregiverDashboardService), deps.jwt.accessSecret),
  );

  return router;
}
