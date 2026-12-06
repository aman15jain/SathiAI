import { randomUUID } from 'node:crypto';
import type { ChatTurn } from '../../ai/ai.types';
import type { DayRef, SpeechStyle, WearableMetric } from './commandRouter';

/** A sensitive action waiting for an explicit yes. Executed only by VoiceAssistantService. */
export type PendingAction =
  | { kind: 'MARK_DOSE'; doseId: string; elderId: string; label: string; status: 'TAKEN' | 'SKIPPED' }
  | { kind: 'PHONE_CALL'; contactId: string; name: string; phone: string }
  | { kind: 'APP_CALL'; userId: string; name: string; media: 'AUDIO' | 'VIDEO' }
  | { kind: 'SEND_MESSAGE'; userId: string; name: string; body: string }
  | { kind: 'SET_LANGUAGE'; language: 'en' | 'hi' }
  | { kind: 'OPEN_REMINDER_EDIT'; medicineId: string; name: string }
  /** Not sensitive: "Shall I read the details?" after listing today's medicines. */
  | { kind: 'READ_DETAILS' };

export interface SlotOption {
  id: string;
  label: string;
}

/** A question the assistant asked to fill in missing information. */
export type SlotRequest =
  | { kind: 'WHICH_MEDICINE'; purpose: 'INFO' | 'PRESCRIPTION' | 'REMINDER'; question?: 'USES' | 'SIDE_EFFECTS'; options: SlotOption[] }
  | { kind: 'WHICH_DOSE'; status: 'TAKEN' | 'SKIPPED'; options: SlotOption[] }
  | { kind: 'WHICH_ELDER'; purpose: 'OPEN_ELDER'; screen: string; options: SlotOption[] }
  | { kind: 'WHICH_CONTACT'; purpose: 'CALL' | 'MESSAGE' | 'CHAT'; media: 'AUDIO' | 'VIDEO'; body?: string; options: SlotOption[] }
  | { kind: 'MESSAGE_BODY'; userId: string; name: string };

export interface ConversationState {
  sessionId: string;
  userId: string;
  /** The last health/medicine topic, so "aur kal?" / "and yesterday?" can be answered. */
  topic?: { kind: 'WEARABLE'; metric: WearableMetric; day: DayRef };
  /** The medicine last talked about, so "iske side effects?" / "what about its side effects?" works. */
  lastMedicine?: string;
  /** Free conversation only, sent to the chat model for follow-ups. App data is never added. */
  chat?: ChatTurn[];
  lastResponse?: { text: string; style: SpeechStyle };
  pending?: { action: PendingAction; question: string; expiresAt: number; unclear: number };
  awaiting?: { slot: SlotRequest; question: string; expiresAt: number; attempts: number };
  updatedAt: number;
}

export const CONVERSATION_TTL_MS = 3 * 60_000;
export const CONFIRMATION_TTL_MS = 60_000;
/** Six exchanges. */
export const MAX_CHAT_TURNS = 12;
const MAX_CONVERSATIONS = 10_000;

/**
 * Short-lived multi-turn context, keyed by the authenticated user id (never by anything the client
 * sends), so one account can never see another account's context. A conversation expires after
 * three idle minutes and a pending confirmation after one; a new app session id starts a fresh
 * conversation. In-memory and per process: a multi-instance deployment would need sticky sessions
 * or a shared store (see docs/voice-assistant.md).
 */
export class ConversationStore {
  private readonly conversations = new Map<string, ConversationState>();

  constructor(private readonly now: () => number = () => Date.now()) {}

  /** The user's current conversation, or a fresh one if it expired or the session id differs. */
  get(userId: string, sessionId?: string): ConversationState {
    const t = this.now();
    const existing = this.conversations.get(userId);
    if (existing && t - existing.updatedAt <= CONVERSATION_TTL_MS && sessionId && existing.sessionId === sessionId) {
      if (existing.pending && existing.pending.expiresAt < t) existing.pending = undefined;
      if (existing.awaiting && existing.awaiting.expiresAt < t) existing.awaiting = undefined;
      return existing;
    }
    const fresh: ConversationState = { sessionId: randomUUID(), userId, updatedAt: t };
    this.save(fresh);
    return fresh;
  }

  save(state: ConversationState): void {
    state.updatedAt = this.now();
    this.conversations.delete(state.userId);
    this.conversations.set(state.userId, state);
    if (this.conversations.size > MAX_CONVERSATIONS) {
      const oldest = this.conversations.keys().next().value;
      if (oldest !== undefined) this.conversations.delete(oldest);
    }
  }

  setPending(state: ConversationState, action: PendingAction, question: string): void {
    state.awaiting = undefined;
    state.pending = { action, question, expiresAt: this.now() + CONFIRMATION_TTL_MS, unclear: 0 };
  }

  setAwaiting(state: ConversationState, slot: SlotRequest, question: string): void {
    state.pending = undefined;
    state.awaiting = { slot, question, expiresAt: this.now() + CONVERSATION_TTL_MS, attempts: 0 };
  }

  clear(userId: string): void {
    this.conversations.delete(userId);
  }
}
