import { Router } from 'express';
import { authenticate } from '../../common/middleware/authenticate';
import { requireRole } from '../../common/middleware/authorize';
import { validate } from '../../common/middleware/validate';
import type { HealthTrackerController } from './healthTracker.controller';
import { addEntrySchema, deleteEntrySchema, logsQuerySchema, overviewQuerySchema, updateEntrySchema } from './healthTracker.validators';

/** Mounted at /api/health-tracker. Elder and linked caregivers; the service applies the sharing rules. */
export function healthTrackerRoutes(controller: HealthTrackerController, accessSecret: string): Router {
  const router = Router();
  router.use(authenticate(accessSecret));
  const elderOrCaregiver = requireRole('ELDER', 'CAREGIVER');

  router.get('/overview', elderOrCaregiver, validate(overviewQuerySchema), controller.overview);
  router.get('/logs', elderOrCaregiver, validate(logsQuerySchema), controller.logs);
  router.post('/logs', elderOrCaregiver, validate(addEntrySchema), controller.add);
  router.patch('/logs/:id', elderOrCaregiver, validate(updateEntrySchema), controller.update);
  router.delete('/logs/:id', elderOrCaregiver, validate(deleteEntrySchema), controller.remove);
  return router;
}
