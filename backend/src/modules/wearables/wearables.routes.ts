import { Router } from 'express';
import { authenticate } from '../../common/middleware/authenticate';
import { requireRole } from '../../common/middleware/authorize';
import { validate } from '../../common/middleware/validate';
import type { WearablesController } from './wearables.controller';
import {
  connectSchema,
  demoReloadSchema,
  disconnectSchema,
  historyQuerySchema,
  scopeQuerySchema,
  sharingSchema,
  summaryQuerySchema,
  syncFailureSchema,
  syncSchema,
} from './wearables.validators';

/** Mounted at /api/wearables. The /demo routes exist only when demo mode is on. */
export function wearablesRoutes(controller: WearablesController, accessSecret: string, demoMode: boolean): Router {
  const router = Router();
  router.use(authenticate(accessSecret));
  const elderOrCaregiver = requireRole('ELDER', 'CAREGIVER');
  const elderOnly = requireRole('ELDER');

  router.get('/status', elderOrCaregiver, validate(scopeQuerySchema), controller.status);
  router.get('/summary', elderOrCaregiver, validate(summaryQuerySchema), controller.summary);
  router.get('/metrics/:metric', elderOrCaregiver, validate(historyQuerySchema), controller.history);

  router.put('/sharing', elderOnly, validate(sharingSchema), controller.setSharing);
  router.post('/connect', elderOnly, validate(connectSchema), controller.connect);
  router.post('/disconnect', elderOnly, validate(disconnectSchema), controller.disconnect);
  router.post('/sync', elderOnly, validate(syncSchema), controller.sync);
  router.post('/sync-failure', elderOnly, validate(syncFailureSchema), controller.syncFailure);

  if (demoMode) {
    router.post('/demo/connect', elderOnly, controller.demoConnect);
    router.post('/demo/reload', elderOnly, validate(demoReloadSchema), controller.demoReload);
  }
  return router;
}
