import type { RequestHandler } from 'express';
import { resolveElderScope, type FamilyAccessCheck } from '../../common/access/elderScope';
import type { CareProvidersService } from './careProviders.service';

export class CareProvidersController {
  constructor(
    private readonly service: CareProvidersService,
    private readonly family: FamilyAccessCheck,
  ) {}

  /** Elder: their own list (read-only). Caregiver: ?elderId= of an ACCEPTED link. */
  list: RequestHandler = async (req, res, next) => {
    try {
      const elderId = await resolveElderScope(req.auth!, req.query.elderId as string | undefined, this.family);
      const providers = await this.service.list(elderId);
      res.json({ success: true, providers });
    } catch (e) {
      next(e);
    }
  };

  create: RequestHandler = async (req, res, next) => {
    try {
      const provider = await this.service.create(req.auth!.userId, req.body);
      res.status(201).json({ success: true, provider });
    } catch (e) {
      next(e);
    }
  };

  update: RequestHandler = async (req, res, next) => {
    try {
      const provider = await this.service.update(req.auth!.userId, req.params.id as string, req.body);
      res.json({ success: true, provider });
    } catch (e) {
      next(e);
    }
  };

  remove: RequestHandler = async (req, res, next) => {
    try {
      await this.service.remove(req.auth!.userId, req.params.id as string);
      res.status(204).send();
    } catch (e) {
      next(e);
    }
  };
}
