import { Router } from 'express';
import { authenticate } from '../../common/middleware/authenticate';
import { requireRole } from '../../common/middleware/authorize';
import { validate } from '../../common/middleware/validate';
import { uuidParamSchema } from '../../common/validators/idParam';
import type { MedicationSafetyController } from './medicationSafety.controller';
import {
  addAllergySchema,
  concernsQuerySchema,
  elderScopeQuerySchema,
  healthProfileSchema,
  resolveConcernSchema,
  sideEffectReportSchema,
  timelineQuerySchema,
} from './medicationSafety.validators';

/** Mounted at /api/medication-safety. */
export function medicationSafetyRoutes(controller: MedicationSafetyController, accessSecret: string): Router {
  const router = Router();
  router.use(authenticate(accessSecret));
  const elderOrCaregiver = requireRole('ELDER', 'CAREGIVER');

  router.get('/summary', elderOrCaregiver, validate(elderScopeQuerySchema), controller.summary);
  router.post('/check', elderOrCaregiver, validate(elderScopeQuerySchema), controller.runCheck);
  router.get('/concerns', elderOrCaregiver, validate(concernsQuerySchema), controller.concerns);
  router.post('/concerns/:id/acknowledge', elderOrCaregiver, validate(uuidParamSchema()), controller.acknowledge);
  router.post('/concerns/:id/resolve', elderOrCaregiver, validate(uuidParamSchema()), validate(resolveConcernSchema), controller.resolve);
  router.get('/timeline', elderOrCaregiver, validate(timelineQuerySchema), controller.timeline);

  router.get('/medicines/:id', elderOrCaregiver, validate(uuidParamSchema()), validate(elderScopeQuerySchema), controller.medicineOverview);
  router.get('/medicines/:id/information', elderOrCaregiver, validate(uuidParamSchema()), validate(elderScopeQuerySchema), controller.medicineInformation);

  router.post('/side-effects', requireRole('ELDER'), validate(sideEffectReportSchema), controller.reportSideEffect);
  router.get('/side-effects', elderOrCaregiver, validate(elderScopeQuerySchema), controller.listSideEffects);

  router.get('/health-profile', elderOrCaregiver, validate(elderScopeQuerySchema), controller.getHealthProfile);
  router.put('/health-profile', requireRole('ELDER'), validate(healthProfileSchema), controller.updateHealthProfile);
  router.post('/allergies', requireRole('ELDER'), validate(addAllergySchema), controller.addAllergy);
  router.delete('/allergies/:id', requireRole('ELDER'), validate(uuidParamSchema()), controller.removeAllergy);

  return router;
}
