import type { RequestHandler } from 'express';
import type { CommunicationService } from './communication.service';
import { iceServersFor, iceTransportPolicy, type IceConfig } from './iceServers';

export class CommunicationController {
  constructor(
    private readonly service: CommunicationService,
    private readonly ice: IceConfig,
  ) {}

  contacts: RequestHandler = async (req, res, next) => {
    try {
      res.json({ success: true, contacts: await this.service.contacts(req.auth!.userId) });
    } catch (e) {
      next(e);
    }
  };

  listMessages: RequestHandler = async (req, res, next) => {
    try {
      const before = req.query.before ? new Date(req.query.before as string) : undefined;
      const limit = req.query.limit ? Number(req.query.limit) : undefined;
      const messages = await this.service.listMessages(req.auth!.userId, req.params.userId as string, before, limit);
      res.json({ success: true, messages });
    } catch (e) {
      next(e);
    }
  };

  sendMessage: RequestHandler = async (req, res, next) => {
    try {
      const { recipientId, body } = req.body as { recipientId: string; body: string };
      const message = await this.service.sendMessage(req.auth!.userId, recipientId, body);
      res.status(201).json({ success: true, message });
    } catch (e) {
      next(e);
    }
  };

  markRead: RequestHandler = async (req, res, next) => {
    try {
      const updated = await this.service.markRead(req.auth!.userId, req.params.userId as string);
      res.json({ success: true, updated });
    } catch (e) {
      next(e);
    }
  };

  unread: RequestHandler = async (req, res, next) => {
    try {
      res.json({ success: true, ...(await this.service.unread(req.auth!.userId)) });
    } catch (e) {
      next(e);
    }
  };

  calls: RequestHandler = async (req, res, next) => {
    try {
      const limit = req.query.limit ? Number(req.query.limit) : undefined;
      res.json({ success: true, calls: await this.service.history(req.auth!.userId, limit) });
    } catch (e) {
      next(e);
    }
  };

  iceServers: RequestHandler = (req, res) => {
    res.json({ success: true, iceServers: iceServersFor(req.auth!.userId, this.ice), iceTransportPolicy: iceTransportPolicy(this.ice) });
  };
}
