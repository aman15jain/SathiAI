import { Router } from 'express';
import { authenticate } from '../../common/middleware/authenticate';
import { requireRole } from '../../common/middleware/authorize';
import { validate } from '../../common/middleware/validate';
import { uuidParamSchema } from '../../common/validators/idParam';
import type { CareProvidersController } from './careProviders.controller';
import { createCareProviderSchema, listCareProvidersQuerySchema, updateCareProviderSchema } from './careProviders.validators';

/** Find Care: GET for the elder and linked caregivers; changes are caregiver-only. */
export function careProvidersRoutes(controller: CareProvidersController, accessSecret: string): Router {
  const router = Router();
  router.use(authenticate(accessSecret));

  router.get('/', validate(listCareProvidersQuerySchema), controller.list);
  router.post('/', requireRole('CAREGIVER'), validate(createCareProviderSchema), controller.create);
  router.patch('/:id', requireRole('CAREGIVER'), validate(uuidParamSchema()), validate(updateCareProviderSchema), controller.update);
  router.delete('/:id', requireRole('CAREGIVER'), validate(uuidParamSchema()), controller.remove);

  return router;
}
