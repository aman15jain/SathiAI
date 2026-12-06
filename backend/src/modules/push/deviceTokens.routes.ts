import { Router } from 'express';
import { z } from 'zod';
import { authenticate } from '../../common/middleware/authenticate';
import { validate } from '../../common/middleware/validate';
import type { DeviceTokenRepository } from './push.types';

const bodySchema = z.object({
  body: z.object({ token: z.string().min(20).max(4096), platform: z.string().max(20).default('android') }),
});

/** POST registers (or re-assigns) this phone's FCM token for the logged-in user; DELETE on logout. */
export function deviceTokenRoutes(repo: DeviceTokenRepository, accessSecret: string): Router {
  const router = Router();
  router.use(authenticate(accessSecret));
  router.post('/', validate(bodySchema), async (req, res, next) => {
    try {
      await repo.upsert(req.auth!.userId, req.body.token, req.body.platform);
      res.status(204).end();
    } catch (e) {
      next(e);
    }
  });
  router.delete('/', validate(bodySchema), async (req, res, next) => {
    try {
      await repo.remove(req.auth!.userId, req.body.token);
      res.status(204).end();
    } catch (e) {
      next(e);
    }
  });
  return router;
}
