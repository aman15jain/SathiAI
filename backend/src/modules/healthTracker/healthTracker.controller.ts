import type { RequestHandler } from 'express';
import type { HealthTrackerService, ManualEntryInput, ManualEntryUpdate } from './healthTracker.service';

type Req = Parameters<RequestHandler>[0];

const wrap =
  (fn: (req: Req) => Promise<unknown>, status = 200): RequestHandler =>
  async (req, res, next) => {
    try {
      const body = await fn(req);
      res.status(status).json({ success: true, ...(body as object) });
    } catch (e) {
      next(e);
    }
  };

/** The elder (self) or a linked caregiver the elder shares health data with; see the service. */
export class HealthTrackerController {
  constructor(private readonly service: HealthTrackerService) {}

  private viewer(req: Req) {
    return this.service.viewer(req.auth!, req.query.elderId as string | undefined);
  }

  overview = wrap(async (req) => this.service.overview(await this.viewer(req), Number(req.query.days ?? 7) === 30 ? 30 : 7));
  logs = wrap(async (req) =>
    this.service.logs(await this.viewer(req), {
      limit: Number(req.query.limit ?? 20),
      before: req.query.before ? new Date(String(req.query.before)) : undefined,
    }),
  );
  add = wrap(async (req) => {
    const b = req.body as ManualEntryInput & { measuredAt: string | Date };
    return { log: await this.service.addEntry(await this.viewer(req), { ...b, measuredAt: new Date(b.measuredAt) }) };
  }, 201);
  update = wrap(async (req) => {
    const b = req.body as ManualEntryUpdate & { measuredAt?: string | Date };
    const input: ManualEntryUpdate = { ...b, measuredAt: b.measuredAt ? new Date(b.measuredAt) : undefined };
    return { log: await this.service.updateEntry(await this.viewer(req), String(req.params.id), input) };
  });
  remove = wrap(async (req) => {
    await this.service.deleteEntry(await this.viewer(req), String(req.params.id));
    return {};
  });
}
