import { logger } from '../config/logger';
import type { MedicationSafetyService } from '../modules/medicationSafety/medicationSafety.service';

/** Periodic medication review: re-runs the deterministic safety checks for every elder with an
 * active medicine. Deterministic; no LLM involved. Single-instance scheduler, like the reminder
 * sweep (see docs/architecture.md on moving to a job runner for multi-instance deployments). */
export async function runMedicationReview(service: MedicationSafetyService): Promise<void> {
  try {
    const reviewed = await service.runPeriodicReview();
    if (reviewed) logger.info({ reviewed }, 'periodic medication review completed');
  } catch (err) {
    logger.error({ err }, 'periodic medication review failed');
  }
}

/** Runs once shortly after start-up (a baseline for existing elders), then every `intervalHours`. */
export function startMedicationReviewInterval(service: MedicationSafetyService, intervalHours: number): NodeJS.Timeout {
  setTimeout(() => void runMedicationReview(service), 30_000).unref();
  const timer = setInterval(() => void runMedicationReview(service), intervalHours * 60 * 60 * 1000);
  timer.unref();
  return timer;
}
