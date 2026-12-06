import { endOfDay, startOfDay } from '../../common/utils/dateRange';
import type { MedicationSafetyRepository } from '../medicationSafety/medicationSafety.types';
import type { MedicinesRepository } from '../medicines/medicines.types';
import type { DoseRepository } from '../reminders/reminders.types';
import type { WearablesService } from '../wearables/wearables.service';
import type { WearablesRepository } from '../wearables/wearables.types';
import type { MessageCardType } from './communication.types';

/**
 * Smart message cards. A card message stores only a type and a reference (a dose, a medication
 * safety concern, or the elder for a health update); what it shows is read live from those
 * records every time it is displayed, with the viewer's own permissions. SathiAI has no
 * appointments, bookings or payments, so there are no cards for them.
 */

export const CARD_TYPES = ['MEDICATION_REMINDER', 'SAFETY_ALERT', 'HEALTH_UPDATE'] as const satisfies readonly MessageCardType[];

export interface DoseCardData {
  id: string;
  elderId: string;
  medicineName: string;
  dosage: string;
  scheduledFor: string;
  /** SCHEDULED | REMINDED | TAKEN | SKIPPED | MISSED, as the reminders module recorded it. */
  status: string;
}

export interface ConcernCardData {
  id: string;
  elderId: string;
  title: string;
  detail: string;
  severity: string;
  status: string;
}

export interface HealthCardData {
  date: string;
  steps: number | null;
  heartRate: { avg: number; min: number; max: number } | null;
  sleepMinutes: number | null;
  lastSyncAt: string | null;
  /** Set when the server runs on synthetic demo data; the app must show it. */
  demoLabel: string | null;
}

export type CardView =
  | { type: 'MEDICATION_REMINDER'; available: true; dose: DoseCardData }
  | { type: 'SAFETY_ALERT'; available: true; concern: ConcernCardData }
  | { type: 'HEALTH_UPDATE'; available: true; health: HealthCardData }
  | { type: MessageCardType; available: false; reason: 'NOT_FOUND' | 'NOT_SHARED' | 'NO_DATA' };

/** Where card content comes from. Implemented over the existing repositories in buildCardSources. */
export interface CardSources {
  dose(doseId: string): Promise<DoseCardData | null>;
  todaysDoses(elderId: string): Promise<DoseCardData[]>;
  concern(elderId: string, concernId: string): Promise<ConcernCardData | null>;
  openConcerns(elderId: string): Promise<ConcernCardData[]>;
  /** The elder's own consent for caregivers to see wearable data (Wearables → sharing). */
  healthShared(elderId: string): Promise<boolean>;
  /** Today's wearable summary, or null when there is nothing recorded. */
  health(elderId: string): Promise<HealthCardData | null>;
}

export interface CardSourceDeps {
  doses: Pick<DoseRepository, 'findById' | 'listForElderInRange'>;
  medicines: Pick<MedicinesRepository, 'findMedicineById'>;
  safety: Pick<MedicationSafetyRepository, 'listConcerns'>;
  wearablesRepo: Pick<WearablesRepository, 'getSettings'>;
  wearables: Pick<WearablesService, 'summary'>;
  now?: () => Date;
}

export function buildCardSources(deps: CardSourceDeps): CardSources {
  const now = deps.now ?? (() => new Date());

  const doseData = async (dose: { id: string; elderId: string; medicineId: string; scheduledFor: Date; status: string }, names = new Map<string, { name: string; dosage: string }>()) => {
    let med = names.get(dose.medicineId);
    if (!med) {
      const m = await deps.medicines.findMedicineById(dose.medicineId);
      med = { name: m?.name ?? 'Medicine', dosage: m?.dosage ?? '' };
      names.set(dose.medicineId, med);
    }
    return { id: dose.id, elderId: dose.elderId, medicineName: med.name, dosage: med.dosage, scheduledFor: dose.scheduledFor.toISOString(), status: dose.status };
  };

  const concernData = (c: { id: string; elderId: string; title: string; detail: string; severity: string; status: string }): ConcernCardData => ({
    id: c.id,
    elderId: c.elderId,
    title: c.title,
    detail: c.detail,
    severity: c.severity,
    status: c.status,
  });

  return {
    async dose(doseId) {
      const dose = await deps.doses.findById(doseId);
      return dose ? doseData(dose) : null;
    },
    async todaysDoses(elderId) {
      const at = now();
      const doses = await deps.doses.listForElderInRange(elderId, startOfDay(at), endOfDay(at));
      const names = new Map<string, { name: string; dosage: string }>();
      const out: DoseCardData[] = [];
      for (const d of [...doses].sort((a, b) => a.scheduledFor.getTime() - b.scheduledFor.getTime())) out.push(await doseData(d, names));
      return out;
    },
    async concern(elderId, concernId) {
      const all = await deps.safety.listConcerns(elderId);
      const c = all.find((x) => x.id === concernId);
      return c ? concernData(c) : null;
    },
    async openConcerns(elderId) {
      return (await deps.safety.listConcerns(elderId, ['OPEN', 'ACKNOWLEDGED'])).map(concernData);
    },
    async healthShared(elderId) {
      return (await deps.wearablesRepo.getSettings(elderId))?.shareWithCaregivers ?? false;
    },
    async health(elderId) {
      const s = await deps.wearables.summary(elderId, 1);
      const hr = s.heartRateToday;
      const data: HealthCardData = {
        date: s.today.date,
        steps: s.today.steps,
        heartRate: hr ? { avg: hr.avg, min: hr.min, max: hr.max } : null,
        sleepMinutes: s.lastSleep?.totalMinutes ?? null,
        lastSyncAt: s.lastSyncAt,
        demoLabel: s.demoLabel,
      };
      return data.steps === null && data.heartRate === null && data.sleepMinutes === null ? null : data;
    },
  };
}
