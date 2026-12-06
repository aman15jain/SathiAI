import type { AuditLogger } from '../../../common/audit/auditLog';
import type { AuthContext } from '../../../common/middleware/authenticate';
import { AppError } from '../../../common/errors/AppError';
import { addDays, daysAgoRange, dayKey, endOfDay, startOfDay } from '../../../common/utils/dateRange';
import { logger } from '../../../config/logger';
import type { ActivityService } from '../../activity/activity.service';
import { classifyDoseTiming } from '../../adherence/doseWindow';
import type { AdherenceService } from '../../adherence/adherence.service';
import type { AiAnswer, AiOrchestratorClient } from '../../ai/ai.types';
import type { CommunicationService } from '../../communication/communication.service';
import type { ContactView } from '../../communication/communication.types';
import type { EmergencyContactRecord, EmergencyRepository } from '../../emergency/emergency.types';
import type { FindCaregiversService } from '../../findCaregivers/findCaregivers.service';
import type { HealthTrackerService } from '../../healthTracker/healthTracker.service';
import type { FamilyService } from '../../family/family.service';
import type { FamilyLinkWithNames } from '../../family/family.types';
import type { GamesRepository } from '../../games/games.types';
import type { MedicationSafetyService } from '../../medicationSafety/medicationSafety.service';
import { detectEmergency } from '../../medicationSafety/symptoms';
import type { MedicineRecord, MedicinesRepository } from '../../medicines/medicines.types';
import type { DoseRecord, DoseRepository } from '../../reminders/reminders.types';
import type { UsersService } from '../../users/users.service';
import { healthVoiceAnswer } from '../../wearables/healthVoice';
import type { WearablesService } from '../../wearables/wearables.service';
import type { VoiceIntentType, VoiceRepository } from '../voice.types';
import { clock, dayAndClock, doseStatusWord, gameName, phrasesFor, screenLabel, type DoseLine, type ElderLine, type Phrases } from './assistantPhrases';
import {
  classifyConfirmation,
  cleanTarget,
  escapeRegex,
  matchOption,
  parseUtterance,
  HEALTH_PROBLEM, routeCommand,
  type Command,
  type CommandCategory,
  type DayRef,
  type SpeechStyle,
  type Utterance,
  type VitalKind,
  type WearableMetric,
} from './commandRouter';
import { MAX_CHAT_TURNS, ConversationStore, type ConversationState, type PendingAction, type SlotOption, type SlotRequest } from './conversationStore';

/** The only actions the app will execute from a voice reply (it ignores anything else). */
export interface AssistantAction {
  type:
    | 'NAVIGATE'
    | 'GO_BACK'
    | 'TRIGGER_SOS'
    | 'CALL_CONTACT'
    | 'START_CALL'
    | 'ANSWER_CALL'
    | 'REJECT_CALL'
    | 'END_CALL'
    | 'STOP_SPEAKING'
    | 'PROFILE_UPDATED';
  screen?: string;
  params?: Record<string, string>;
  contactId?: string;
  contactName?: string;
  phone?: string;
  userId?: string;
  name?: string;
  media?: 'AUDIO' | 'VIDEO';
  preferredLanguage?: 'en' | 'hi';
}

export interface AssistantResult {
  sessionId: string;
  category: CommandCategory;
  type: 'information' | 'action' | 'confirmation' | 'question';
  response: string;
  /** What to read aloud when it differs from the text (a cited answer without its source line). */
  speech: string | null;
  /** Speech language for TTS: Hindi replies use hi-IN, English and Hinglish use en-IN. */
  language: 'en' | 'hi';
  style: SpeechStyle;
  action: AssistantAction | null;
  /** The assistant asked something and the app should listen again. */
  expectsReply: boolean;
  awaiting: 'CONFIRMATION' | 'CHOICE' | 'TEXT' | null;
  options: string[];
  /** App data that changed and should be reloaded ('doses', 'messages', 'profile'). */
  refresh: string[];
}

export interface VoiceAssistantDeps {
  conversations: ConversationStore;
  voiceRepo: VoiceRepository;
  doses: Pick<DoseRepository, 'listForElderInRange'>;
  medicines: Pick<MedicinesRepository, 'listMedicinesForElder'>;
  adherence: Pick<AdherenceService, 'markTaken' | 'markSkipped'>;
  activity: Pick<ActivityService, 'dailySummary'>;
  games: Pick<GamesRepository, 'listActiveGames' | 'listSessionsForElder'>;
  emergency: Pick<EmergencyRepository, 'listContactsForElder' | 'findActiveEventForElder'>;
  family: Pick<FamilyService, 'list' | 'assertCaregiverCanAccessElder'>;
  users: Pick<UsersService, 'updateProfile'>;
  communication: Pick<CommunicationService, 'contacts' | 'sendMessage' | 'canCommunicate'>;
  audit: AuditLogger;
  /** Same grace period the dose lifecycle uses (MISSED_DOSE_GRACE_MINUTES). */
  missedAfterMinutes: number;
  safety?: Pick<MedicationSafetyService, 'reportSideEffect' | 'listConcerns'>;
  health?: Pick<WearablesService, 'summary'>;
  tracker?: Pick<HealthTrackerService, 'viewer' | 'overview'>;
  bookings?: Pick<FindCaregiversService, 'listBookings'>;
  ai?: Pick<AiOrchestratorClient, 'askGeneralQuestion' | 'askMedicineQuestion'>;
  now?: () => Date;
}

type Role = 'ELDER' | 'CAREGIVER';
interface Ctx {
  userId: string;
  role: Role;
  u: Utterance;
  style: SpeechStyle;
  P: Phrases;
  state: ConversationState;
}
type Reply = Omit<AssistantResult, 'sessionId' | 'language' | 'style' | 'speech'> & { speech?: string | null };

const ELDER_SCREENS = new Set([
  'home', 'medicines', 'today_schedule', 'medicine_history', 'medicine_safety', 'side_effect_report', 'health_profile', 'add_medicine',
  'wearables', 'activity', 'games', 'emergency_contacts', 'care_team', 'family', 'communication', 'profile', 'edit_profile', 'settings', 'voice',
  'health_tracker', 'find_caregivers',
]);
const CAREGIVER_SCREENS = new Set(['home', 'family', 'alerts', 'notifications', 'profile', 'edit_profile', 'settings', 'communication', 'voice', 'find_caregivers']);
const CAREGIVER_ELDER_SCREENS: Record<string, string> = { wearables: 'elder_health', health_tracker: 'elder_health_tracker', medicine_safety: 'elder_safety', care_team: 'elder_care_team', medicines: 'elder_safety' };
const METRIC_ROUTE: Record<WearableMetric, string> = { STEPS: 'STEPS', SLEEP: 'SLEEP_SESSION', HEART_RATE: 'HEART_RATE' };

const RELATION_GROUPS: string[][] = [
  ['daughter', 'beti', 'bitiya', 'betiya', 'बेटी', 'बिटिया'],
  ['son', 'beta', 'bete', 'बेटा', 'बेटे'],
  ['mother', 'mom', 'mum', 'mummy', 'mommy', 'maa', 'ma', 'mata', 'mataji', 'amma', 'मां', 'माँ', 'मम्मी', 'माता'],
  ['father', 'dad', 'daddy', 'papa', 'pitaji', 'pita', 'abba', 'पापा', 'पिता', 'पिताजी'],
  ['wife', 'patni', 'पत्नी'],
  ['husband', 'pati', 'पति'],
  ['brother', 'bhai', 'bhaiya', 'भाई', 'भैया'],
  ['sister', 'behen', 'bahen', 'didi', 'बहन', 'दीदी'],
  ['grandson', 'pota', 'nati', 'पोता', 'नाती'],
  ['granddaughter', 'poti', 'natin', 'पोती', 'नातिन'],
  ['grandmother', 'grandma', 'nani', 'dadi', 'नानी', 'दादी'],
  ['grandfather', 'grandpa', 'nana', 'dada', 'नाना', 'दादा'],
];
const GENERIC_PEOPLE = new Set([
  ...RELATION_GROUPS.flat(),
  'caregiver', 'carer', 'care giver', 'family', 'elder', 'parent', 'parents', 'relative', 'kid', 'child', 'children',
  'केयरगिवर', 'परिवार', 'family member', 'family wale', 'ghar wale', 'gharwale',
]);

const VOICE_LOG_INTENT: Partial<Record<CommandCategory, VoiceIntentType>> = {
  MEDICINE_QUERY: 'MEDICINE_INFO',
  MEDICINE_STATUS: 'MEDICINE_STATUS',
  DOSE_ACTION: 'DOSE_ACTION',
  REMINDER_MANAGEMENT: 'REMINDER_MANAGEMENT',
  HEALTH_QUERY: 'HEALTH_STATUS',
  WEARABLE_QUERY: 'HEALTH_STATUS',
  ACTIVITY_QUERY: 'ACTIVITY_STATUS',
  GAME_CONTROL: 'GAME_CONTROL',
  NAVIGATION: 'NAVIGATION',
  EMERGENCY_SOS: 'EMERGENCY_SOS',
  CALL_CONTACT: 'CALL_CONTACT',
  COMMUNICATION: 'COMMUNICATION',
  PROFILE_SETTINGS: 'PROFILE_SETTINGS',
  SIDE_EFFECT_REPORT: 'SIDE_EFFECT_REPORT',
  CONVERSATION_CONTROL: 'CONVERSATION_CONTROL',
  GENERAL_QUESTION: 'MEDICINE_INFO',
  UNKNOWN: 'UNKNOWN',
};

/**
 * Phase 16: the Alexa-style voice assistant's deterministic dispatcher.
 *
 * - `routeCommand` (pure regex rules) decides WHAT was asked; this service decides whether it is
 *   allowed and executes it, always through the existing services and their business rules.
 * - The LLM (Python agentic-ai) is only ever asked informational questions; its answer is returned
 *   as text with `action: null` and can never trigger anything.
 * - Sensitive actions (mark a dose, call, message, change language) are held as a pending action
 *   and run only after a clear "yes". Anything unclear never executes.
 * - SOS is never triggered here: it only opens the existing SOS confirmation screen.
 * - Elder scope comes from the access token; a caregiver's elder is re-authorised (ACCEPTED family
 *   link) at the moment of every read or action, never taken from earlier conversation state.
 */
export class VoiceAssistantService {
  private readonly now: () => Date;

  constructor(private readonly deps: VoiceAssistantDeps) {
    this.now = deps.now ?? (() => new Date());
  }

  async process(auth: AuthContext, transcript: string, requestedLanguage: string | undefined, sessionId: string | undefined): Promise<AssistantResult> {
    if (auth.role !== 'ELDER' && auth.role !== 'CAREGIVER') throw AppError.forbidden();
    const role = auth.role;
    const u = parseUtterance(transcript);
    const style: SpeechStyle = u.style === 'en' && requestedLanguage === 'hi' ? 'hi' : u.style;
    const state = this.deps.conversations.get(auth.userId, sessionId);
    const ctx: Ctx = { userId: auth.userId, role, u, style, P: phrasesFor(style), state };

    const reply = await this.dispatch(ctx);
    if (!(reply.category === 'CONVERSATION_CONTROL' && reply.response === state.lastResponse?.text)) {
      state.lastResponse = { text: reply.response, style };
    }
    this.deps.conversations.save(state);

    if (role === 'ELDER') {
      const intentType = VOICE_LOG_INTENT[reply.category] ?? 'UNKNOWN';
      try {
        await this.deps.voiceRepo.createInteraction({ elderId: auth.userId, transcript, language: style === 'hi' ? 'hi' : 'en', intentType });
      } catch (err) {
        logger.error({ err }, 'logging a voice interaction failed');
      }
    }
    return { ...reply, speech: reply.speech ?? null, sessionId: state.sessionId, language: style === 'hi' ? 'hi' : 'en', style };
  }

  // ---------------------------------------------------------------- dispatch

  private async dispatch(ctx: Ctx): Promise<Reply> {
    const { u, P, state, role } = ctx;
    if (!u.text) return info('UNKNOWN', P.unknown());

    // Red-flag symptoms always escalate first, whatever else is going on.
    if (detectEmergency(u.raw).isEmergency) {
      state.pending = undefined;
      state.awaiting = undefined;
      if (role === 'CAREGIVER') return act('EMERGENCY_SOS', P.caregiverEmergency(), { type: 'NAVIGATE', screen: 'alerts' });
      await this.recordSideEffect(ctx.userId, u.raw, ctx.style);
      return act('EMERGENCY_SOS', P.emergencyRedFlag(), { type: 'TRIGGER_SOS' });
    }

    if (state.pending) return this.handlePending(ctx);
    if (state.awaiting) {
      const slotReply = await this.handleAwaiting(ctx);
      if (slotReply) return slotReply;
    }

    // "aur kal?" / "and yesterday?" after a health answer.
    const followUp = u.text.match(/^(?:and |aur |or |what about |how about |और )?(yesterday|today|kal|aaj|कल|आज)(?: ka| ki| ke| का| की| के)?(?: kya| क्या)?$/);
    if (followUp && state.topic?.kind === 'WEARABLE') {
      const day: DayRef = /yesterday|kal|कल/.test(followUp[1] ?? '') ? 'YESTERDAY' : 'TODAY';
      return this.handleCommand(ctx, { category: 'WEARABLE_QUERY', metric: state.topic.metric, day });
    }

    return this.handleCommand(ctx, routeCommand(u, role));
  }

  private async handlePending(ctx: Ctx): Promise<Reply> {
    const { u, P, state } = ctx;
    const pending = state.pending!;
    const answer = classifyConfirmation(u.text);
    if (answer === 'YES') {
      state.pending = undefined;
      return this.execute(ctx, pending.action);
    }
    if (answer === 'NO') {
      state.pending = undefined;
      return info('CONVERSATION_CONTROL', P.cancelled());
    }
    const cmd = routeCommand(u, ctx.role);
    if (cmd.category === 'CONVERSATION_CONTROL' && cmd.name === 'REPEAT') return confirm(pending.question);
    if (cmd.category !== 'UNKNOWN' && cmd.category !== 'GENERAL_QUESTION' && cmd.category !== 'CONVERSATION_CONTROL') {
      // A different, clear command: the pending action is dropped (never executed) and the new one handled.
      state.pending = undefined;
      return this.handleCommand(ctx, cmd);
    }
    pending.unclear += 1;
    if (pending.unclear >= 2) {
      state.pending = undefined;
      return info('CONVERSATION_CONTROL', P.notDoneUnclear());
    }
    return confirm(P.sayYesOrNo(pending.question));
  }

  /** Returns null when the utterance is a new command instead of an answer. */
  private async handleAwaiting(ctx: Ctx): Promise<Reply | null> {
    const { u, P, state } = ctx;
    const awaiting = state.awaiting!;
    const cmd = routeCommand(u, ctx.role);
    if ((cmd.category === 'CONVERSATION_CONTROL' && (cmd.name === 'CANCEL' || cmd.name === 'STOP')) || classifyConfirmation(u.text) === 'NO') {
      state.awaiting = undefined;
      return info('CONVERSATION_CONTROL', P.cancelled());
    }
    if (cmd.category === 'CONVERSATION_CONTROL' && cmd.name === 'REPEAT') return question(awaiting.question, awaiting.slot.kind === 'MESSAGE_BODY' ? 'TEXT' : 'CHOICE', optionLabels(awaiting.slot));

    const slot = awaiting.slot;
    if (slot.kind === 'MESSAGE_BODY') {
      state.awaiting = undefined;
      return this.askToSendMessage(ctx, { userId: slot.userId, name: slot.name }, u.raw);
    }

    const chosen = matchOption(u.text, slot.options);
    if (chosen) {
      state.awaiting = undefined;
      return this.fillSlot(ctx, slot, chosen);
    }
    if (cmd.category !== 'UNKNOWN' && cmd.category !== 'GENERAL_QUESTION') {
      state.awaiting = undefined;
      return null;
    }
    awaiting.attempts += 1;
    if (awaiting.attempts >= 2) {
      state.awaiting = undefined;
      return info('CONVERSATION_CONTROL', P.cancelled());
    }
    return question(P.didntGetOption(awaiting.question), 'CHOICE', optionLabels(slot));
  }

  /** The user picked one of the offered options. Sensitive follow-ups still ask for a yes. */
  private async fillSlot(ctx: Ctx, slot: Exclude<SlotRequest, { kind: 'MESSAGE_BODY' }>, chosen: SlotOption): Promise<Reply> {
    const { P } = ctx;
    switch (slot.kind) {
      case 'WHICH_MEDICINE':
        if (slot.purpose === 'INFO') return this.askAiAboutMedicine(ctx, chosen.label, slot.question === 'SIDE_EFFECTS');
        if (slot.purpose === 'PRESCRIPTION') {
          return act('MEDICINE_QUERY', P.openingPrescription(chosen.label), { type: 'NAVIGATE', screen: 'prescription', params: { medicineId: chosen.id } });
        }
        return this.askConfirm(ctx, 'REMINDER_MANAGEMENT', { kind: 'OPEN_REMINDER_EDIT', medicineId: chosen.id, name: chosen.label }, P.reminderChangeConfirm(chosen.label));
      case 'WHICH_DOSE': {
        const { doses, meds } = await this.todayDoses(ctx.userId);
        const dose = doses.find((d) => d.id === chosen.id);
        return dose ? this.confirmDose(ctx, dose, meds, slot.status) : info('DOSE_ACTION', P.noDoseDue());
      }
      case 'WHICH_ELDER':
        return this.openElder(ctx, { elderId: chosen.id, name: chosen.label }, slot.screen);
      case 'WHICH_CONTACT': {
        const contact = (await this.deps.communication.contacts(ctx.userId)).find((c) => c.userId === chosen.id);
        if (!contact) return info('COMMUNICATION', P.noContact(chosen.label));
        if (slot.purpose === 'CALL') return this.confirmAppCall(ctx, contact, slot.media);
        if (slot.purpose === 'CHAT') return act('COMMUNICATION', P.openingChat(contact.name), { type: 'NAVIGATE', screen: 'chat', params: { userId: contact.userId } });
        return this.askToSendMessage(ctx, contact, slot.body);
      }
    }
  }

  // ---------------------------------------------------------------- commands

  private async handleCommand(ctx: Ctx, cmd: Command): Promise<Reply> {
    const { P, role, userId } = ctx;
    switch (cmd.category) {
      case 'CONVERSATION_CONTROL':
        return this.control(ctx, cmd);
      case 'EMERGENCY_SOS':
        ctx.state.pending = undefined;
        ctx.state.awaiting = undefined;
        if (role === 'CAREGIVER') return act('EMERGENCY_SOS', P.caregiverEmergency(), { type: 'NAVIGATE', screen: 'alerts' });
        // Never triggers SOS: opens the existing confirmation screen, where a person must press SOS.
        return act('EMERGENCY_SOS', P.sos(), { type: 'TRIGGER_SOS' });
      case 'SIDE_EFFECT_REPORT': {
        if (role !== 'ELDER') return info('SIDE_EFFECT_REPORT', P.notForYourAccount());
        const result = await this.recordSideEffect(userId, ctx.u.raw, ctx.style);
        const advice = result && !result.isEmergency ? await this.careAdvice(ctx) : null;
        return info('SIDE_EFFECT_REPORT', [result?.message ?? P.sideEffectFailed(), advice].filter(Boolean).join(' '), ['safety']);
      }
      case 'DOSE_ACTION':
        if (role !== 'ELDER') return info('DOSE_ACTION', P.caregiverCannotMarkDose());
        return this.doseAction(ctx, cmd.name === 'SKIPPED' ? 'SKIPPED' : 'TAKEN', cmd.target ?? '');
      case 'MEDICINE_STATUS':
        if (role === 'CAREGIVER') return this.caregiverQuery(ctx, { category: 'CAREGIVER_QUERY', name: cmd.name === 'MISSED' ? 'MISSED' : 'ADHERENCE' });
        return this.medicineStatus(ctx, cmd.name === 'MISSED');
      case 'MEDICINE_QUERY':
        if (cmd.name === 'REFUSE_CHANGE') return info('MEDICINE_QUERY', P.refuseMedicineChange());
        // A caregiver may ask what a medicine is for (reference text only), never for an elder's list.
        if (role !== 'ELDER' && cmd.name === 'INFO') return this.askAi(ctx, 'MEDICINE_QUERY', ctx.u.raw);
        if (role !== 'ELDER') return info('MEDICINE_QUERY', P.notForYourAccount());
        return this.medicineQuery(ctx, cmd);
      case 'REMINDER_MANAGEMENT':
        if (role !== 'ELDER') return info('REMINDER_MANAGEMENT', P.notForYourAccount());
        return this.reminders(ctx, cmd);
      case 'WEARABLE_QUERY':
        if (role === 'CAREGIVER') return this.caregiverQuery(ctx, { category: 'CAREGIVER_QUERY', name: 'OPEN_ELDER', screen: 'elder_health' });
        return this.wearable(ctx, cmd.metric ?? 'STEPS', cmd.day ?? 'TODAY', cmd.show ?? false);
      case 'BOOKING_QUERY':
        return this.bookings(ctx, cmd.name ?? 'LIST');
      case 'HEALTH_QUERY':
        if (cmd.name === 'VITAL' && cmd.vital) {
          if (role === 'CAREGIVER') return this.caregiverQuery(ctx, { category: 'CAREGIVER_QUERY', name: 'OPEN_ELDER', screen: 'elder_health_tracker' });
          return this.vital(ctx, cmd.vital);
        }
        if (role === 'CAREGIVER') return this.caregiverQuery(ctx, { category: 'CAREGIVER_QUERY', name: 'SUMMARY' });
        return this.healthSummary(ctx);
      case 'ACTIVITY_QUERY':
        if (role !== 'ELDER') return this.caregiverQuery(ctx, { category: 'CAREGIVER_QUERY', name: 'SUMMARY' });
        return this.activity(ctx, cmd.name === 'GAME_RESULTS');
      case 'GAME_CONTROL':
        if (role !== 'ELDER') return info('GAME_CONTROL', P.notForYourAccount());
        return this.games(ctx, cmd);
      case 'CAREGIVER_QUERY':
        return this.caregiverQuery(ctx, cmd);
      case 'NAVIGATION':
        return this.navigate(ctx, cmd.screen ?? 'home');
      case 'CALL_CONTACT':
        return this.call(ctx, cmd);
      case 'COMMUNICATION':
        return this.communicate(ctx, cmd);
      case 'PROFILE_SETTINGS': {
        const language = cmd.language ?? 'en';
        return this.askConfirm(ctx, 'PROFILE_SETTINGS', { kind: 'SET_LANGUAGE', language }, P.languageConfirm(language));
      }
      case 'GENERAL_QUESTION':
        return this.askAi(ctx, 'GENERAL_QUESTION', ctx.u.raw);
      case 'UNKNOWN':
      default:
        // Nothing to confirm, so a bare yes/no is not conversation. Everything else is: it gets a
        // natural spoken answer, which can never carry an action.
        if (classifyConfirmation(ctx.u.text) !== 'UNCLEAR') return info('UNKNOWN', P.unknown());
        return this.askAi(ctx, 'UNKNOWN', ctx.u.raw, P.unknown());
    }
  }

  private control(ctx: Ctx, cmd: Command): Reply {
    const { P, state } = ctx;
    switch (cmd.name) {
      case 'STOP':
        state.pending = undefined;
        state.awaiting = undefined;
        return { ...info('CONVERSATION_CONTROL', P.ok()), type: 'action', action: { type: 'STOP_SPEAKING' } };
      case 'CANCEL': {
        const hadSomething = Boolean(state.pending || state.awaiting);
        state.pending = undefined;
        state.awaiting = undefined;
        return info('CONVERSATION_CONTROL', hadSomething ? P.cancelled() : P.ok());
      }
      case 'REPEAT':
        return info('CONVERSATION_CONTROL', state.lastResponse?.text ?? P.nothingToRepeat());
      default:
        return info('CONVERSATION_CONTROL', P.capabilities(ctx.role));
    }
  }

  // ---------------------------------------------------------------- medicines

  private async todayDoses(elderId: string): Promise<{ doses: DoseRecord[]; meds: Map<string, MedicineRecord> }> {
    const now = this.now();
    const [doses, meds] = await Promise.all([
      this.deps.doses.listForElderInRange(elderId, startOfDay(now), endOfDay(now)),
      this.deps.medicines.listMedicinesForElder(elderId, true),
    ]);
    return { doses: [...doses].sort((a, b) => a.scheduledFor.getTime() - b.scheduledFor.getTime()), meds: new Map(meds.map((m) => [m.id, m])) };
  }

  private line(d: DoseRecord, meds: Map<string, MedicineRecord>, style: SpeechStyle): DoseLine {
    const m = meds.get(d.medicineId);
    return { name: m?.name ?? 'medicine', dosage: m?.dosage ?? '', time: clock(d.scheduledFor, style), status: doseStatusWord(d.status, style) };
  }

  private async medicineStatus(ctx: Ctx, missed: boolean): Promise<Reply> {
    const { P, style } = ctx;
    const { doses, meds } = await this.todayDoses(ctx.userId);
    if (missed) {
      const names = doses.filter((d) => d.status === 'MISSED').map((d) => `${meds.get(d.medicineId)?.name ?? 'medicine'} (${clock(d.scheduledFor, style)})`);
      return info('MEDICINE_STATUS', names.length ? P.missedToday(names) : P.noneMissed());
    }
    return info('MEDICINE_STATUS', P.takenToday(doses.filter((d) => d.status === 'TAKEN').length, doses.length));
  }

  private async doseAction(ctx: Ctx, status: 'TAKEN' | 'SKIPPED', text: string): Promise<Reply> {
    const { P, style } = ctx;
    const now = this.now();
    const { doses, meds } = await this.todayDoses(ctx.userId);
    const named = findMedicines(text, [...meds.values()]);
    const relevant = doses.filter((d) => (d.status === 'SCHEDULED' || d.status === 'REMINDED') && (!named.length || named.some((m) => m.id === d.medicineId)));
    const due = relevant.filter((d) => {
      const t = classifyDoseTiming(d.scheduledFor, now, this.deps.missedAfterMinutes);
      return t === 'ON_TIME' || t === 'LATE';
    });
    if (due.length === 0) {
      const early = relevant.find((d) => classifyDoseTiming(d.scheduledFor, now, this.deps.missedAfterMinutes) === 'TOO_EARLY');
      if (early) return info('DOSE_ACTION', P.doseTooEarly(meds.get(early.medicineId)?.name ?? 'this medicine', clock(early.scheduledFor, style)));
      return info('DOSE_ACTION', P.noDoseDue());
    }
    if (due.length === 1 && due[0]) return this.confirmDose(ctx, due[0], meds, status);
    const options = due.map((d) => ({ id: d.id, label: `${meds.get(d.medicineId)?.name ?? 'medicine'} ${clock(d.scheduledFor, style)}` }));
    return this.askChoice(ctx, 'DOSE_ACTION', { kind: 'WHICH_DOSE', status, options }, P.whichDose(options.map((o) => o.label)));
  }

  private confirmDose(ctx: Ctx, dose: DoseRecord, meds: Map<string, MedicineRecord>, status: 'TAKEN' | 'SKIPPED'): Reply {
    const l = this.line(dose, meds, ctx.style);
    return this.askConfirm(ctx, 'DOSE_ACTION', { kind: 'MARK_DOSE', doseId: dose.id, elderId: ctx.userId, label: `${l.name} ${l.dosage}`.trim(), status }, ctx.P.confirmDose(l, status));
  }

  private async medicineQuery(ctx: Ctx, cmd: Command): Promise<Reply> {
    const { P, style } = ctx;
    const text = cmd.target ?? ctx.u.text;
    const active = await this.deps.medicines.listMedicinesForElder(ctx.userId, false);

    if (cmd.name === 'LIST_TODAY') {
      const { doses } = await this.todayDoses(ctx.userId);
      if (doses.length === 0) return info('MEDICINE_QUERY', active.length ? P.medsTodayNone() : P.noMedicines());
      return this.askConfirm(ctx, 'MEDICINE_QUERY', { kind: 'READ_DETAILS' }, P.medsTodayCount(doses.length));
    }

    const named = findMedicines(text, active);
    if (cmd.name === 'PRESCRIPTION') {
      if (!active.length) return info('MEDICINE_QUERY', P.noMedicines());
      const only = named.length === 1 ? named[0] : active.length === 1 ? active[0] : undefined;
      if (only) return this.openPrescription(ctx, only);
      const pool = named.length ? named : active;
      return this.askChoice(ctx, 'MEDICINE_QUERY', { kind: 'WHICH_MEDICINE', purpose: 'PRESCRIPTION', options: pool.map(medOption) }, P.whichMedicine(pool.map((m) => m.name)));
    }

    // INFO
    // "What about its side effects?" after talking about one medicine.
    const last = ctx.state.lastMedicine;
    const wantsSideEffects = /side effects?|dushprabhav|साइड इफेक्ट|दुष्प्रभाव/.test(text);
    const refersBack =
      /\b(it|its|this|iske|iska|iski|isse|uske|uska|yeh|ye)\b|इसके|इसका|इसकी|यह|ये|उसके/.test(text) && /side effects?|used for|use of|kis kaam|kis ?liye|साइड इफेक्ट|दुष्प्रभाव|किस काम|किसलिए/.test(text);
    if (last && !named.length && (refersBack || /^(?:and |aur |और |what about |how about )*(?:the |its )?(?:side effects?|साइड इफेक्ट)(?: kya hain| क्या हैं)?$/.test(text))) {
      return this.askAiAboutMedicine(ctx, last, wantsSideEffects);
    }
    if (named.length === 1 && named[0] && /\b(kidney|liver|warnings?|precautions?|interact\w*|together|with|food|alcohol|pregnan\w*|stor(e|age)|dos(e|age)|overdose|allerg\w*)\b|के साथ|सावधानी|खुराक/.test(text)) {
      // A specific question: sent in the person's own words, so the knowledge base finds that section.
      ctx.state.lastMedicine = named[0].name;
      return this.askAi(ctx, 'MEDICINE_QUERY', ctx.u.raw);
    }
    if (named.length === 1 && named[0]) return this.askAiAboutMedicine(ctx, named[0].name, wantsSideEffects);
    if (named.length > 1) {
      return this.askChoice(ctx, 'MEDICINE_QUERY', { kind: 'WHICH_MEDICINE', purpose: 'INFO', question: wantsSideEffects ? 'SIDE_EFFECTS' : 'USES', options: named.map(medOption) }, P.whichMedicine(named.map((m) => m.name)));
    }
    const aboutOwnMedicine = /\b(my|meri|mera|mere|apni)\b.*\b(medicines?|medication|dawai|dawa|goli|tablets?)\b|\b(medicines?|dawai|dawa)\b.*\b(ke baare|ke bare|about)\b|(मेरी|मेरा|मेरे).*(दवा|दवाई|गोली)/.test(text);
    if (aboutOwnMedicine) {
      if (!active.length) return info('MEDICINE_QUERY', P.noMedicines());
      if (active.length === 1 && active[0]) return this.askAiAboutMedicine(ctx, active[0].name, wantsSideEffects);
      return this.askChoice(ctx, 'MEDICINE_QUERY', { kind: 'WHICH_MEDICINE', purpose: 'INFO', question: wantsSideEffects ? 'SIDE_EFFECTS' : 'USES', options: active.map(medOption) }, P.whichMedicine(active.map((m) => m.name)));
    }
    // A medicine the elder doesn't take, named in Hinglish ("Metformin kis kaam aati hai"):
    // ask the knowledge base in English so its keyword rules recognise the question.
    const hinglishName = style === 'hinglish' ? text.match(/^(?:yeh |ye |is |meri |mera )?([a-z][a-z0-9-]{2,}(?: [a-z][a-z0-9-]{2,})?) (?:kis kaam|kis liye|kisliye|ke side effects?|ke baare|ke bare|ki jaankari)/) : null;
    if (hinglishName?.[1] && !HEALTH_PROBLEM.test(hinglishName[1])) return this.askAiAboutMedicine(ctx, hinglishName[1], wantsSideEffects);
    return this.askAi(ctx, 'MEDICINE_QUERY', ctx.u.raw);
  }

  private openPrescription(ctx: Ctx, m: MedicineRecord): Reply {
    return act('MEDICINE_QUERY', ctx.P.openingPrescription(m.name), { type: 'NAVIGATE', screen: 'prescription', params: { medicineId: m.id } });
  }

  private askAiAboutMedicine(ctx: Ctx, name: string, sideEffects: boolean): Promise<Reply> {
    const q = ctx.style === 'hi' ? (sideEffects ? `${name} के साइड इफेक्ट क्या हैं?` : `${name} किस काम आती है?`) : sideEffects ? `What are the side effects of ${name}?` : `What is ${name} used for?`;
    ctx.state.lastMedicine = name;
    return this.ai(ctx, 'MEDICINE_QUERY', ctx.P.aiUnavailable(), (ai) => ai.askMedicineQuestion(ctx.userId, q, ctx.style));
  }

  /** Conversation and open questions. The AI service answers anything about a medicine from the
   * medicine knowledge base with its safety checks, and only the rest by free conversation. */
  private async askAi(ctx: Ctx, category: CommandCategory, query: string, unavailable = ctx.P.aiUnavailable()): Promise<Reply> {
    return this.ai(ctx, category, unavailable, async (ai) => {
      const history = ctx.state.chat ?? [];
      const answer = await ai.askGeneralQuestion(ctx.userId, query, ctx.style, { history, usePatientContext: ctx.role === 'ELDER' });
      // Only model-written conversation is remembered: never medicine answers or the person's data.
      if (answer.sources.some((s) => s === 'sarvam' || s === 'gemini')) {
        ctx.state.chat = [...history, { role: 'user' as const, text: query }, { role: 'assistant' as const, text: (answer.chatText ?? answer.response).slice(0, 2000) }].slice(-MAX_CHAT_TURNS);
      }
      return answer;
    });
  }

  /** Everyday care advice after a symptom was recorded. Only the model-written part is used: no
   * medicine is mentioned, because the symptom may be a side effect of one. */
  private async careAdvice(ctx: Ctx): Promise<string | null> {
    if (!this.deps.ai) return null;
    try {
      const query = ctx.u.raw;
      const answer = await this.deps.ai.askGeneralQuestion(ctx.userId, query, ctx.style, { history: [], usePatientContext: false });
      if (!answer.chatText) return null;
      ctx.state.chat = [...(ctx.state.chat ?? []), { role: 'user' as const, text: query }, { role: 'assistant' as const, text: answer.chatText.slice(0, 2000) }].slice(-MAX_CHAT_TURNS);
      return answer.chatText;
    } catch {
      return null;
    }
  }

  /** Informational only: whatever the AI says is returned as text, never as an action. */
  private async ai(ctx: Ctx, category: CommandCategory, unavailable: string, ask: (ai: NonNullable<VoiceAssistantDeps['ai']>) => Promise<AiAnswer>): Promise<Reply> {
    if (!this.deps.ai) return info(category, unavailable);
    try {
      const answer = await ask(this.deps.ai);
      return { ...info(category, answer.response || unavailable), speech: answer.response ? (answer.spoken ?? null) : null };
    } catch {
      return info(category, unavailable);
    }
  }

  private async reminders(ctx: Ctx, cmd: Command): Promise<Reply> {
    const { P, style } = ctx;
    if (cmd.name === 'SETTINGS') return act('REMINDER_MANAGEMENT', P.openingReminderSettings(), { type: 'NAVIGATE', screen: 'settings' });
    if (cmd.name === 'CHANGE') {
      const active = await this.deps.medicines.listMedicinesForElder(ctx.userId, false);
      if (!active.length) return info('REMINDER_MANAGEMENT', P.noMedicines());
      const named = findMedicines(cmd.target ?? '', active);
      const one = named.length === 1 ? named[0] : active.length === 1 ? active[0] : undefined;
      if (one) return this.askConfirm(ctx, 'REMINDER_MANAGEMENT', { kind: 'OPEN_REMINDER_EDIT', medicineId: one.id, name: one.name }, P.reminderChangeConfirm(one.name));
      const pool = named.length ? named : active;
      return this.askChoice(ctx, 'REMINDER_MANAGEMENT', { kind: 'WHICH_MEDICINE', purpose: 'REMINDER', options: pool.map(medOption) }, P.whichMedicine(pool.map((m) => m.name)));
    }
    // UPCOMING
    const now = this.now();
    const [doses, meds] = await Promise.all([
      this.deps.doses.listForElderInRange(ctx.userId, startOfDay(now), endOfDay(addDays(now, 1))),
      this.deps.medicines.listMedicinesForElder(ctx.userId, true),
    ]);
    const medMap = new Map(meds.map((m) => [m.id, m]));
    const next = doses
      .filter((d) => (d.status === 'SCHEDULED' || d.status === 'REMINDED') && classifyDoseTiming(d.scheduledFor, now, this.deps.missedAfterMinutes) !== 'TOO_LATE')
      .sort((a, b) => a.scheduledFor.getTime() - b.scheduledFor.getTime())[0];
    if (!next) return info('REMINDER_MANAGEMENT', P.noUpcoming());
    return info('REMINDER_MANAGEMENT', P.nextDose(this.line(next, medMap, style), dayKey(next.scheduledFor) !== dayKey(now)));
  }

  // ---------------------------------------------------------------- health, activity, games

  private async wearable(ctx: Ctx, metric: WearableMetric, day: DayRef, show: boolean): Promise<Reply> {
    const { P, style } = ctx;
    ctx.state.topic = { kind: 'WEARABLE', metric, day };
    const navigate: AssistantAction | null = show ? { type: 'NAVIGATE', screen: 'wearable_metric', params: { metric: METRIC_ROUTE[metric] } } : null;
    if (!this.deps.health) return info('WEARABLE_QUERY', P.healthReadFailed());
    let response: string;
    try {
      const s = await this.deps.health.summary(ctx.userId, 14);
      const prefix = s.demoMode ? P.demoPrefix() : '';
      const yesterdayKey = previousDayKey(s.today.date);
      const yesterday = s.daily.find((d) => d.date === yesterdayKey) ?? null;
      if (day === 'WEEK' && metric === 'SLEEP') {
        response = healthVoiceAnswer('sleep this week', s, this.now(), style === 'hi' ? 'hi' : 'en');
      } else if (metric === 'STEPS') {
        response = prefix + P.stepsDay(day === 'YESTERDAY' ? (yesterday?.steps ?? null) : s.today.steps, day === 'YESTERDAY');
      } else if (metric === 'SLEEP') {
        const minutes = day === 'YESTERDAY' && yesterday?.sleepMinutes != null ? yesterday.sleepMinutes : (s.lastSleep?.totalMinutes ?? null);
        response = prefix + P.sleepLastNight(minutes);
      } else {
        const hr = s.latest.HEART_RATE;
        response = prefix + P.heartRate(hr ? hr.value : null, hr ? clock(new Date(hr.measuredAt), style) : null, s.heartRateToday ? { min: s.heartRateToday.min, max: s.heartRateToday.max } : null);
      }
    } catch {
      response = P.healthReadFailed();
    }
    return navigate ? act('WEARABLE_QUERY', response, navigate) : info('WEARABLE_QUERY', response);
  }

  private async healthSummary(ctx: Ctx): Promise<Reply> {
    const { P } = ctx;
    const { doses } = await this.todayDoses(ctx.userId);
    const taken = doses.filter((d) => d.status === 'TAKEN').length;
    if (!this.deps.health) return info('HEALTH_QUERY', P.takenToday(taken, doses.length));
    try {
      const s = await this.deps.health.summary(ctx.userId, 7);
      const text = P.healthSummary(s.today.steps, s.lastSleep?.totalMinutes ?? null, s.latest.HEART_RATE?.value ?? null, taken, doses.length);
      return info('HEALTH_QUERY', (s.demoMode ? P.demoPrefix() : '') + text);
    } catch {
      return info('HEALTH_QUERY', `${P.takenToday(taken, doses.length)} ${P.healthReadFailed()}`);
    }
  }

  /** The last value in the Health Tracker, as recorded. Never judged. */
  private async vital(ctx: Ctx, kind: VitalKind): Promise<Reply> {
    const { P, style } = ctx;
    if (!this.deps.tracker) return info('HEALTH_QUERY', P.healthReadFailed());
    try {
      const o = await this.deps.tracker.overview(await this.deps.tracker.viewer({ userId: ctx.userId, role: 'ELDER' }, undefined), 30);
      const v = o.vitals;
      let value: string | null = null;
      let at: string | undefined;
      if (kind === 'BLOOD_PRESSURE' && v?.bloodPressure) {
        value = `${Math.round(v.bloodPressure.systolic)}/${Math.round(v.bloodPressure.diastolic)} mmHg`;
        at = v.bloodPressure.measuredAt;
      } else {
        const r = kind === 'BLOOD_GLUCOSE' ? v?.bloodGlucose : kind === 'BLOOD_OXYGEN' ? v?.bloodOxygen : kind === 'BODY_TEMPERATURE' ? v?.bodyTemperature : null;
        if (r) {
          // Shown in °F everywhere else in the app.
          value = kind === 'BODY_TEMPERATURE' ? `${((r.value * 9) / 5 + 32).toFixed(1)} °F` : kind === 'BLOOD_OXYGEN' ? `${Math.round(r.value)}%` : `${Math.round(r.value)} ${r.unit}`;
          at = r.measuredAt;
        }
      }
      return info('HEALTH_QUERY', (value && o.demoMode ? P.demoPrefix() : '') + P.vital(kind, value, at ? dayAndClock(new Date(at), style) : ''));
    } catch {
      return info('HEALTH_QUERY', P.healthReadFailed());
    }
  }

  private async bookings(ctx: Ctx, name: string): Promise<Reply> {
    const { P, style, role } = ctx;
    if (name === 'FIND') return act('BOOKING_QUERY', P.opening(screenLabel('find_caregivers', style)), { type: 'NAVIGATE', screen: 'find_caregivers' });
    if (!this.deps.bookings) return info('BOOKING_QUERY', P.bookingsFailed());
    try {
      // Scoped by the bookings service: an elder's own, or a caregiver's ACCEPTED linked elders.
      const upcoming = await this.deps.bookings.listBookings({ userId: ctx.userId, role }, { scope: 'upcoming' });
      const next = [...upcoming].sort((a, b) => a.startAt.getTime() - b.startAt.getTime())[0];
      if (next && name === 'CHANGE') return act('BOOKING_QUERY', P.bookingChange(), { type: 'NAVIGATE', screen: 'booking', params: { bookingId: next.id } });
      return info(
        'BOOKING_QUERY',
        P.bookings(upcoming.length, next ? { service: next.serviceTitle, name: next.professionalName, when: dayAndClock(next.startAt, style), elder: role === 'CAREGIVER' ? next.elderName : null } : null),
      );
    } catch {
      return info('BOOKING_QUERY', P.bookingsFailed());
    }
  }

  private async activity(ctx: Ctx, gameResults: boolean): Promise<Reply> {
    const { P, style } = ctx;
    const { from, to } = daysAgoRange(7, this.now());
    if (gameResults) {
      const [sessions, games] = await Promise.all([this.deps.games.listSessionsForElder(ctx.userId, from, to), this.deps.games.listActiveGames()]);
      const last = [...sessions].sort((a, b) => b.createdAt.getTime() - a.createdAt.getTime())[0];
      const game = last ? games.find((g) => g.id === last.gameId) : undefined;
      return info('ACTIVITY_QUERY', P.gameResults(sessions.length, last ? { name: game ? gameName(game.type, style) : 'a game', score: last.score } : null));
    }
    const days = await this.deps.activity.dailySummary(ctx.userId, from, to);
    return info('ACTIVITY_QUERY', P.activity(days.filter((d) => d.active).length, days.length));
  }

  private games(ctx: Ctx, cmd: Command): Reply {
    const { P, style } = ctx;
    if (cmd.name === 'INSTRUCTIONS') return info('GAME_CONTROL', cmd.game ? P.gameInstructions(cmd.game) : P.gameInstructionsGeneral());
    if (cmd.name === 'OPEN' && cmd.game) return act('GAME_CONTROL', P.openingGame(gameName(cmd.game, style)), { type: 'NAVIGATE', screen: 'game', params: { game: cmd.game } });
    return act('GAME_CONTROL', P.openingGames(), { type: 'NAVIGATE', screen: 'games' });
  }

  // ---------------------------------------------------------------- navigation

  private navigate(ctx: Ctx, screen: string): Promise<Reply> | Reply {
    const { P, role, style } = ctx;
    if (screen === 'BACK') return act('NAVIGATION', P.goingBack(), { type: 'GO_BACK' });
    if (screen === 'home' || (role === 'CAREGIVER' && screen === 'caregiver_dashboard')) return act('NAVIGATION', P.goingHome(), { type: 'NAVIGATE', screen: 'home' });
    let target = screen;
    if (role === 'ELDER') {
      if (screen === 'alerts') target = 'medicine_safety';
      if (screen === 'notifications' || screen === 'chat') target = 'communication';
      if (!ELDER_SCREENS.has(target)) return info('NAVIGATION', P.screenNotAvailable());
    } else {
      if (CAREGIVER_ELDER_SCREENS[screen]) return this.caregiverQuery(ctx, { category: 'CAREGIVER_QUERY', name: 'OPEN_ELDER', screen: CAREGIVER_ELDER_SCREENS[screen] });
      if (screen === 'chat') target = 'communication';
      if (!CAREGIVER_SCREENS.has(target)) return info('NAVIGATION', P.screenNotAvailable());
    }
    return act('NAVIGATION', P.opening(screenLabel(target, style)), { type: 'NAVIGATE', screen: target });
  }

  // ---------------------------------------------------------------- calls & messages

  private async call(ctx: Ctx, cmd: Command): Promise<Reply> {
    const { P, role } = ctx;
    const media = cmd.media ?? 'AUDIO';
    if (cmd.name === 'EMERGENCY_CONTACT') {
      if (role !== 'ELDER') return info('CALL_CONTACT', P.notForYourAccount());
      const contacts = await this.deps.emergency.listContactsForElder(ctx.userId);
      const first = [...contacts].sort((a, b) => a.priority - b.priority)[0];
      if (!first) return info('CALL_CONTACT', P.noEmergencyContact());
      return this.askConfirm(ctx, 'CALL_CONTACT', { kind: 'PHONE_CALL', contactId: first.id, name: first.name, phone: first.phone }, P.callPhoneConfirm(first.name));
    }
    const target = cmd.target ?? '';
    const resolved = await this.resolvePerson(ctx, target);
    if (cmd.name === 'PHONE' || (resolved.kind === 'PHONE' && media === 'AUDIO')) {
      const phone = resolved.kind === 'PHONE' ? resolved.phone : resolved.kind === 'APP' ? resolved.phone : undefined;
      if (!phone) return info('CALL_CONTACT', P.noContact(cleanTarget(target) || target));
      return this.askConfirm(ctx, 'CALL_CONTACT', { kind: 'PHONE_CALL', contactId: phone.id, name: phone.name, phone: phone.phone }, P.callPhoneConfirm(phone.name));
    }
    if (resolved.kind === 'MANY') {
      return this.askChoice(ctx, 'CALL_CONTACT', { kind: 'WHICH_CONTACT', purpose: 'CALL', media, options: resolved.options }, P.whichContact(resolved.options.map((o) => o.label)));
    }
    if (resolved.kind === 'APP') return this.confirmAppCall(ctx, resolved.contact, media, resolved.phone);
    if (resolved.kind === 'NO_FAMILY') return info('CALL_CONTACT', P.noFamilyLinked());
    return info('CALL_CONTACT', P.noContact(cleanTarget(target) || target));
  }

  private confirmAppCall(ctx: Ctx, contact: { userId: string; name: string; online: boolean }, media: 'AUDIO' | 'VIDEO', phone?: EmergencyContactRecord): Reply {
    const { P } = ctx;
    if (!contact.online && phone && media === 'AUDIO') {
      // Not reachable in the app: offer an ordinary phone call instead (still needs a yes).
      return this.askConfirm(ctx, 'CALL_CONTACT', { kind: 'PHONE_CALL', contactId: phone.id, name: phone.name, phone: phone.phone }, P.callPhoneConfirm(phone.name));
    }
    const q = contact.online ? P.callAppConfirm(contact.name, media) : P.callAppOfflineConfirm(contact.name, media);
    return this.askConfirm(ctx, 'CALL_CONTACT', { kind: 'APP_CALL', userId: contact.userId, name: contact.name, media }, q);
  }

  private async communicate(ctx: Ctx, cmd: Command): Promise<Reply> {
    const { P } = ctx;
    switch (cmd.name) {
      case 'ANSWER_CALL':
        return act('COMMUNICATION', P.answeringCall(), { type: 'ANSWER_CALL' });
      case 'REJECT_CALL':
        return act('COMMUNICATION', P.rejectingCall(), { type: 'REJECT_CALL' });
      case 'END_CALL':
        return act('COMMUNICATION', P.endingCall(), { type: 'END_CALL' });
      case 'OPEN_CHAT': {
        if (!cmd.target) return act('COMMUNICATION', P.openingChat(), { type: 'NAVIGATE', screen: 'communication' });
        const r = await this.resolvePerson(ctx, cmd.target, false);
        if (r.kind === 'APP') return act('COMMUNICATION', P.openingChat(r.contact.name), { type: 'NAVIGATE', screen: 'chat', params: { userId: r.contact.userId } });
        if (r.kind === 'MANY') return this.askChoice(ctx, 'COMMUNICATION', { kind: 'WHICH_CONTACT', purpose: 'CHAT', media: 'AUDIO', options: r.options }, P.whichContact(r.options.map((o) => o.label)));
        return act('COMMUNICATION', P.openingChat(), { type: 'NAVIGATE', screen: 'communication' });
      }
      case 'SEND_MESSAGE': {
        const r = await this.resolvePerson(ctx, cmd.target ?? '', false);
        if (r.kind === 'MANY') {
          return this.askChoice(ctx, 'COMMUNICATION', { kind: 'WHICH_CONTACT', purpose: 'MESSAGE', media: 'AUDIO', body: cmd.body, options: r.options }, P.whichContact(r.options.map((o) => o.label)));
        }
        if (r.kind === 'NO_FAMILY') return info('COMMUNICATION', P.noFamilyLinked());
        if (r.kind !== 'APP') return info('COMMUNICATION', P.noContact(cleanTarget(cmd.target ?? '') || (cmd.target ?? '')));
        return this.askToSendMessage(ctx, r.contact, cmd.body);
      }
      default:
        return info('COMMUNICATION', P.unknown());
    }
  }

  private askToSendMessage(ctx: Ctx, contact: { userId: string; name: string }, body: string | undefined): Reply {
    const { P } = ctx;
    const text = body?.trim().slice(0, 1000);
    if (!text) return this.askText(ctx, 'COMMUNICATION', { kind: 'MESSAGE_BODY', userId: contact.userId, name: contact.name }, P.messageAskBody(contact.name));
    const hint = /\b(help|madad|emergency)\b|मदद|बचाओ/i.test(text) ? ` ${P.messageHelpHint()}` : '';
    return this.askConfirm(ctx, 'COMMUNICATION', { kind: 'SEND_MESSAGE', userId: contact.userId, name: contact.name, body: text }, `${P.messageConfirm(contact.name, text)}${hint}`);
  }

  /**
   * Who "my daughter" / "Priya" / "mummy" is, among people this account may contact: linked family
   * (ACCEPTED links, in-app) first, then — for an elder — their own emergency contacts (phone).
   */
  private async resolvePerson(
    ctx: Ctx,
    rawTarget: string,
    allowPhone = true,
  ): Promise<
    | { kind: 'APP'; contact: ContactView; phone?: EmergencyContactRecord }
    | { kind: 'PHONE'; phone: EmergencyContactRecord }
    | { kind: 'MANY'; options: SlotOption[] }
    | { kind: 'NONE' }
    | { kind: 'NO_FAMILY' }
  > {
    const t = cleanTarget(rawTarget);
    const contacts = await this.deps.communication.contacts(ctx.userId);
    const phones = allowPhone && ctx.role === 'ELDER' ? await this.deps.emergency.listContactsForElder(ctx.userId) : [];
    if (!t) return contacts.length ? { kind: 'MANY', options: contacts.map(contactOption) } : { kind: 'NO_FAMILY' };

    const byName = contacts.filter((c) => nameMatches(c.name, t));
    const [onlyByName] = byName;
    if (byName.length === 1 && onlyByName) {
      return { kind: 'APP', contact: onlyByName, phone: phones.find((p) => nameMatches(p.name, firstName(onlyByName.name)) || nameMatches(onlyByName.name, firstName(p.name))) };
    }
    if (byName.length > 1) return { kind: 'MANY', options: byName.map(contactOption) };

    const phoneMatches = phones.filter((p) => (p.relationship && relationMatches(p.relationship, t)) || nameMatches(p.name, t));
    const [p] = phoneMatches;
    if (phoneMatches.length === 1 && p) {
      const linked = contacts.find((c) => nameMatches(c.name, firstName(p.name)) || nameMatches(p.name, firstName(c.name)));
      return linked ? { kind: 'APP', contact: linked, phone: p } : { kind: 'PHONE', phone: p };
    }

    if (isGenericPerson(t)) {
      if (contacts.length === 1 && contacts[0]) return { kind: 'APP', contact: contacts[0] };
      if (contacts.length > 1) return { kind: 'MANY', options: contacts.map(contactOption) };
      const first = [...phoneMatches].sort((a, b) => a.priority - b.priority)[0];
      if (first) return { kind: 'PHONE', phone: first };
      return contacts.length === 0 && phones.length === 0 ? { kind: 'NO_FAMILY' } : { kind: 'NONE' };
    }
    return { kind: 'NONE' };
  }

  // ---------------------------------------------------------------- caregiver

  private async linkedElders(caregiverId: string): Promise<{ elderId: string; name: string }[]> {
    const links = (await this.deps.family.list(caregiverId)) as FamilyLinkWithNames[];
    return links.filter((l) => l.status === 'ACCEPTED' && l.caregiverId === caregiverId).map((l) => ({ elderId: l.elderId, name: l.elderName ?? l.elderEmail }));
  }

  private async elderLine(caregiverId: string, elder: { elderId: string; name: string }): Promise<ElderLine> {
    // Re-authorised for every read: a link revoked mid-conversation stops access immediately.
    await this.deps.family.assertCaregiverCanAccessElder(caregiverId, elder.elderId);
    const { doses, meds } = await this.todayDoses(elder.elderId);
    const [concerns, active] = await Promise.all([
      this.deps.safety ? this.deps.safety.listConcerns(elder.elderId, false) : Promise.resolve([]),
      this.deps.emergency.findActiveEventForElder(elder.elderId),
    ]);
    const open = concerns.filter((c) => c.status !== 'RESOLVED');
    return {
      name: elder.name,
      taken: doses.filter((d) => d.status === 'TAKEN').length,
      total: doses.length,
      missed: doses.filter((d) => d.status === 'MISSED').map((d) => meds.get(d.medicineId)?.name ?? 'a medicine'),
      openConcerns: open.length,
      concernTitles: open.slice(0, 3).map((c) => c.title),
      emergency: active !== null,
    };
  }

  private async caregiverQuery(ctx: Ctx, cmd: Command): Promise<Reply> {
    const { P, style } = ctx;
    if (ctx.role !== 'CAREGIVER') return info('CAREGIVER_QUERY', P.notForYourAccount());
    const elders = await this.linkedElders(ctx.userId);
    if (!elders.length) return info('CAREGIVER_QUERY', P.noElders());

    if (cmd.name === 'OPEN_ELDER') {
      const screen = cmd.screen ?? 'elder_health';
      const t = cleanTarget(cmd.target ?? '');
      const matches = t ? elders.filter((e) => nameMatches(e.name, t)) : [];
      const pick = matches.length === 1 ? matches[0] : elders.length === 1 && (!t || isGenericPerson(t) || matches.length === 0) ? elders[0] : undefined;
      if (pick) return this.openElder(ctx, pick, screen);
      const pool = matches.length > 1 ? matches : elders;
      const options = pool.map((e) => ({ id: e.elderId, label: e.name }));
      return this.askChoice(ctx, 'CAREGIVER_QUERY', { kind: 'WHICH_ELDER', purpose: 'OPEN_ELDER', screen, options }, P.whichElder(options.map((o) => o.label)));
    }

    const rows = await Promise.all(elders.map((e) => this.elderLine(ctx.userId, e)));
    void style;
    switch (cmd.name) {
      case 'MISSED':
        return info('CAREGIVER_QUERY', P.missedByElder(rows));
      case 'SAFETY_ALERTS':
        return info('CAREGIVER_QUERY', P.safetyAlerts(rows));
      case 'ADHERENCE':
        return info('CAREGIVER_QUERY', P.adherenceToday(rows));
      default:
        return info('CAREGIVER_QUERY', P.elderSummary(rows));
    }
  }

  private async openElder(ctx: Ctx, elder: { elderId: string; name: string }, screen: string): Promise<Reply> {
    await this.deps.family.assertCaregiverCanAccessElder(ctx.userId, elder.elderId);
    return act('CAREGIVER_QUERY', ctx.P.openingElder(elder.name, screenLabel(screen, ctx.style)), { type: 'NAVIGATE', screen, params: { elderId: elder.elderId } });
  }

  // ---------------------------------------------------------------- pending / slots

  private askConfirm(ctx: Ctx, category: CommandCategory, action: PendingAction, q: string): Reply {
    this.deps.conversations.setPending(ctx.state, action, q);
    return { ...confirm(q), category };
  }

  private askChoice(ctx: Ctx, category: CommandCategory, slot: Exclude<SlotRequest, { kind: 'MESSAGE_BODY' }>, q: string): Reply {
    this.deps.conversations.setAwaiting(ctx.state, slot, q);
    return { ...question(q, 'CHOICE', slot.options.map((o) => o.label)), category };
  }

  private askText(ctx: Ctx, category: CommandCategory, slot: Extract<SlotRequest, { kind: 'MESSAGE_BODY' }>, q: string): Reply {
    this.deps.conversations.setAwaiting(ctx.state, slot, q);
    return { ...question(q, 'TEXT', []), category };
  }

  /** Runs a confirmed action. Ownership and permissions are checked again here, at execution time. */
  private async execute(ctx: Ctx, action: PendingAction): Promise<Reply> {
    const { P, style, userId, role } = ctx;
    const audit = () => this.deps.audit.log({ actorId: userId, action: 'VOICE_ACTION_CONFIRMED', targetType: 'VoiceCommand', metadata: { kind: action.kind } }).catch(() => undefined);
    switch (action.kind) {
      case 'READ_DETAILS': {
        const { doses, meds } = await this.todayDoses(userId);
        return info('MEDICINE_QUERY', doses.length ? P.medsDetails(doses.map((d) => this.line(d, meds, style))) : P.medsTodayNone());
      }
      case 'MARK_DOSE': {
        if (role !== 'ELDER' || action.elderId !== userId) return info('DOSE_ACTION', P.caregiverCannotMarkDose());
        try {
          const result = action.status === 'TAKEN' ? await this.deps.adherence.markTaken(userId, action.doseId) : await this.deps.adherence.markSkipped(userId, action.doseId);
          await audit();
          const note = result.safety && result.safety.newConcernIds.length ? ` ${P.safetyNote()}` : '';
          return info('DOSE_ACTION', P.doseDone(action.label, action.status) + note, ['doses']);
        } catch (err) {
          if (err instanceof AppError) return info('DOSE_ACTION', P.doseNotRecorded(err.message));
          throw err;
        }
      }
      case 'PHONE_CALL': {
        if (role !== 'ELDER') return info('CALL_CONTACT', P.notForYourAccount());
        const contact = (await this.deps.emergency.listContactsForElder(userId)).find((c) => c.id === action.contactId);
        if (!contact) return info('CALL_CONTACT', P.noContact(action.name));
        await audit();
        return act('CALL_CONTACT', P.callingPhone(contact.name), { type: 'CALL_CONTACT', contactId: contact.id, contactName: contact.name, phone: contact.phone });
      }
      case 'APP_CALL': {
        if (!(await this.deps.communication.canCommunicate(userId, action.userId))) return info('CALL_CONTACT', P.noContact(action.name));
        await audit();
        return act('CALL_CONTACT', P.callingApp(action.name, action.media), { type: 'START_CALL', userId: action.userId, name: action.name, media: action.media });
      }
      case 'SEND_MESSAGE': {
        try {
          await this.deps.communication.sendMessage(userId, action.userId, action.body);
          await audit();
          return info('COMMUNICATION', P.messageSent(action.name), ['messages']);
        } catch (err) {
          if (err instanceof AppError) return info('COMMUNICATION', P.noContact(action.name));
          throw err;
        }
      }
      case 'SET_LANGUAGE': {
        await this.deps.users.updateProfile(userId, { preferredLanguage: action.language });
        await audit();
        const next = phrasesFor(action.language === 'hi' ? 'hi' : 'en');
        return { ...act('PROFILE_SETTINGS', next.languageChanged(action.language), { type: 'PROFILE_UPDATED', preferredLanguage: action.language }), refresh: ['profile'] };
      }
      case 'OPEN_REMINDER_EDIT':
        return act('REMINDER_MANAGEMENT', P.opening(action.name), { type: 'NAVIGATE', screen: 'medicine_detail', params: { medicineId: action.medicineId } });
    }
  }

  private async recordSideEffect(elderId: string, text: string, style?: string) {
    if (!this.deps.safety) return null;
    try {
      return await this.deps.safety.reportSideEffect(elderId, text, 'VOICE', style);
    } catch (err) {
      logger.error({ err }, 'recording a voice side-effect report failed');
      return null;
    }
  }
}

// ---------------------------------------------------------------- helpers

function info(category: CommandCategory, response: string, refresh: string[] = []): Reply {
  return { category, type: 'information', response, action: null, expectsReply: false, awaiting: null, options: [], refresh };
}

function act(category: CommandCategory, response: string, action: AssistantAction): Reply {
  return { category, type: 'action', response, action, expectsReply: false, awaiting: null, options: [], refresh: [] };
}

function confirm(q: string): Reply {
  return { category: 'CONVERSATION_CONTROL', type: 'confirmation', response: q, action: null, expectsReply: true, awaiting: 'CONFIRMATION', options: [], refresh: [] };
}

function question(q: string, awaiting: 'CHOICE' | 'TEXT', options: string[]): Reply {
  return { category: 'CONVERSATION_CONTROL', type: 'question', response: q, action: null, expectsReply: true, awaiting, options, refresh: [] };
}

function optionLabels(slot: { kind: string; options?: SlotOption[] }): string[] {
  return slot.options?.map((o) => o.label) ?? [];
}

const medOption = (m: MedicineRecord): SlotOption => ({ id: m.id, label: m.name });
const contactOption = (c: ContactView): SlotOption => ({ id: c.userId, label: c.name });
const firstName = (name: string) => name.trim().split(/\s+/)[0] ?? name;

function words(s: string): string[] {
  return s
    .toLowerCase()
    .split(/[^\p{L}\p{M}\p{N}]+/u)
    .filter((w) => w.length >= 2);
}

/** True when the target names this person ("priya", "priya sharma", or the full name). */
function nameMatches(name: string, target: string): boolean {
  const t = words(target);
  const n = words(name);
  if (!t.length || !n.length) return false;
  return n.some((w) => w.length >= 3 && t.includes(w)) || target.toLowerCase().includes(name.toLowerCase());
}

function relationMatches(relationship: string, target: string): boolean {
  const rel = words(relationship);
  const t = words(target);
  if (rel.some((w) => t.includes(w))) return true;
  return RELATION_GROUPS.some((group) => group.some((g) => rel.includes(g)) && group.some((g) => t.includes(g)));
}

function isGenericPerson(target: string): boolean {
  const t = target.toLowerCase().trim();
  return GENERIC_PEOPLE.has(t) || words(t).some((w) => GENERIC_PEOPLE.has(w));
}

/** The elder's medicines named in the text (by name, generic or brand name). */
function findMedicines(text: string, meds: MedicineRecord[]): MedicineRecord[] {
  const t = text.toLowerCase();
  return meds.filter((m) =>
    [m.name, m.genericName, m.brandName]
      .filter((n): n is string => Boolean(n))
      .flatMap((n) => words(n).filter((w) => w.length >= 4 && /^\p{L}/u.test(w)))
      .some((w) => new RegExp(`(^|[^\\p{L}])${escapeRegex(w)}([^\\p{L}]|$)`, 'u').test(t)),
  );
}

function previousDayKey(key: string): string {
  const [y = 1970, m = 1, d = 1] = key.split('-').map(Number);
  const dt = new Date(Date.UTC(y, m - 1, d));
  dt.setUTCDate(dt.getUTCDate() - 1);
  return dt.toISOString().slice(0, 10);
}
