import type { RequestHandler } from 'express';
import { AppError } from '../../common/errors/AppError';
import { contentDisposition, parseRange, type AttachmentKind } from './communication.attachments';
import type { CommunicationService } from './communication.service';
import type { MessageCardType } from './communication.types';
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

  contactPhoto: RequestHandler = async (req, res, next) => {
    try {
      const photo = await this.service.contactPhoto(req.auth!.userId, req.params.userId as string);
      // The app re-requests when the contact's photoUpdatedAt changes, so nothing is cached here.
      res.set({ 'Content-Type': photo.mimeType, 'Cache-Control': 'private, no-store', 'Content-Length': String(photo.data.length), 'X-Content-Type-Options': 'nosniff' });
      res.send(photo.data);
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

  sendAttachment: RequestHandler = async (req, res, next) => {
    try {
      if (!Buffer.isBuffer(req.body)) throw AppError.badRequest('Please choose a file to send.');
      const q = req.query as Record<string, string | undefined>;
      const message = await this.service.sendAttachment(req.auth!.userId, q.recipientId!, q.kind as AttachmentKind, req.body, {
        fileName: q.fileName,
        durationMs: q.durationMs === undefined ? undefined : Number(q.durationMs),
        caption: q.caption,
      });
      res.status(201).json({ success: true, message });
    } catch (e) {
      next(e);
    }
  };

  sendCard: RequestHandler = async (req, res, next) => {
    try {
      const { recipientId, type, refId } = req.body as { recipientId: string; type: MessageCardType; refId?: string };
      const message = await this.service.sendCard(req.auth!.userId, recipientId, type, refId);
      res.status(201).json({ success: true, message });
    } catch (e) {
      next(e);
    }
  };

  cardOptions: RequestHandler = async (req, res, next) => {
    try {
      res.json({ success: true, ...(await this.service.cardOptions(req.auth!.userId, req.params.userId as string)) });
    } catch (e) {
      next(e);
    }
  };

  card: RequestHandler = async (req, res, next) => {
    try {
      res.json({ success: true, card: await this.service.resolveCard(req.auth!.userId, req.params.id as string) });
    } catch (e) {
      next(e);
    }
  };

  search: RequestHandler = async (req, res, next) => {
    try {
      res.json({ success: true, ...(await this.service.search(req.auth!.userId, String(req.query.q ?? ''))) });
    } catch (e) {
      next(e);
    }
  };

  /** Public route: the signed URL is the credential (an <img>/<video> can't send a bearer token). */
  attachmentContent: RequestHandler = async (req, res, next) => {
    try {
      const q = req.query as { u: string; exp: string; sig: string };
      const a = await this.service.attachmentContent(req.params.id as string, q.u, Number(q.exp), q.sig);
      const inline = a.mimeType.startsWith('image/') || a.mimeType.startsWith('video/') || a.mimeType.startsWith('audio/') || a.mimeType === 'application/pdf';
      res.set({
        'Content-Type': a.mimeType,
        'Content-Disposition': contentDisposition(inline ? 'inline' : 'attachment', a.fileName),
        'Cache-Control': 'private, max-age=3600, no-transform',
        'Accept-Ranges': 'bytes',
        'X-Content-Type-Options': 'nosniff',
        // The app's web build is served from another origin; the signature still guards access.
        'Cross-Origin-Resource-Policy': 'cross-origin',
        'Content-Security-Policy': "default-src 'none'; sandbox",
      });
      const range = parseRange(req.headers.range, a.data.length);
      if (range === 'invalid') {
        res.status(416).set('Content-Range', `bytes */${a.data.length}`).end();
        return;
      }
      if (range) {
        res.status(206).set({ 'Content-Range': `bytes ${range.start}-${range.end}/${a.data.length}`, 'Content-Length': String(range.end - range.start + 1) });
        res.end(a.data.subarray(range.start, range.end + 1));
        return;
      }
      res.set('Content-Length', String(a.data.length));
      res.end(a.data);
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
