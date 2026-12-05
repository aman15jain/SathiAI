import type { RequestHandler } from 'express';
import type { HealthMetricType } from './healthMetrics';
import type { IncomingHealthRecord, WearablesService } from './wearables.service';
import type { WearablePlatform } from './wearables.types';

type Handler = (req: Parameters<RequestHandler>[0]) => Promise<unknown>;

const wrap =
  (fn: Handler, status = 200): RequestHandler =>
  async (req, res, next) => {
    try {
      const body = await fn(req);
      res.status(status).json({ success: true, ...(body as object) });
    } catch (e) {
      next(e);
    }
  };

/** Reads: elder (self) or a linked caregiver the elder shares with. Writes: elder only (routes). */
export class WearablesController {
  constructor(private readonly service: WearablesService) {}

  private viewer(req: Parameters<RequestHandler>[0]) {
    return this.service.resolveViewer(req.auth!, req.query.elderId as string | undefined);
  }

  status = wrap(async (req) => this.service.status(await this.viewer(req)));
  summary = wrap(async (req) => this.service.summary(await this.viewer(req), Number(req.query.days ?? 7)));
  history = wrap(async (req) => this.service.history(await this.viewer(req), req.params.metric as HealthMetricType, Number(req.query.days ?? 7)));

  setSharing = wrap(async (req) => this.service.setSharing(req.auth!.userId, (req.body as { shareWithCaregivers: boolean }).shareWithCaregivers));
  connect = wrap(async (req) => {
    const { platform, grantedMetrics } = req.body as { platform: WearablePlatform; grantedMetrics: string[] };
    return { connection: await this.service.connect(req.auth!.userId, platform, grantedMetrics) };
  });
  disconnect = wrap(async (req) => ({ connection: await this.service.disconnect(req.auth!.userId, (req.body as { platform: WearablePlatform }).platform) }));
  sync = wrap(async (req) => {
    const { platform, records } = req.body as { platform: WearablePlatform; records: IncomingHealthRecord[] };
    return this.service.sync(req.auth!.userId, platform, records);
  });
  syncFailure = wrap(async (req) => {
    const { platform, error } = req.body as { platform: WearablePlatform; error: string };
    return { connection: await this.service.reportSyncFailure(req.auth!.userId, platform, error) };
  });

  demoConnect = wrap(async (req) => this.service.demoConnect(req.auth!.userId));
  demoReload = wrap(async (req) => this.service.demoReload(req.auth!.userId, !!(req.body as { reset?: boolean }).reset));
}
