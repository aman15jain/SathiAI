import express, { Router, type RequestHandler } from 'express';
import { AppError } from '../../common/errors/AppError';
import { authenticate } from '../../common/middleware/authenticate';
import { requireRole } from '../../common/middleware/authorize';
import { validate } from '../../common/middleware/validate';
import { MAX_UPLOAD_BYTES } from './communication.attachments';
import type { CommunicationController } from './communication.controller';
import {
  attachmentContentSchema,
  callHistorySchema,
  cardOptionsSchema,
  listMessagesSchema,
  markReadSchema,
  messageIdSchema,
  searchSchema,
  sendAttachmentSchema,
  sendCardSchema,
  sendMessageSchema,
} from './communication.validators';

/** Reads an attachment upload as raw bytes; its type is decided from the bytes, not the header. */
function rawAttachmentBody(): RequestHandler {
  const parse = express.raw({ type: () => true, limit: MAX_UPLOAD_BYTES });
  return (req, res, next) =>
    parse(req, res, (err?: unknown) => {
      if (!err) return next();
      if ((err as { type?: string }).type === 'entity.too.large') {
        return next(new AppError(413, 'PAYLOAD_TOO_LARGE', `That file is too large. The limit is ${MAX_UPLOAD_BYTES / (1024 * 1024)} MB.`));
      }
      return next(AppError.badRequest('The file could not be read. Please try again.'));
    });
}

/** Family communication REST API. Calls themselves are set up over Socket.IO (communication.gateway.ts). */
export function communicationRoutes(controller: CommunicationController, accessSecret: string): Router {
  const router = Router();
  // Before authentication: an image or video element can't send a bearer token, so the download
  // URL is signed for one viewer and expires (see AttachmentSigner); the service re-checks access.
  router.get('/attachments/:id/content', validate(attachmentContentSchema), controller.attachmentContent);

  router.use(authenticate(accessSecret));
  router.use(requireRole('ELDER', 'CAREGIVER'));

  router.get('/contacts', controller.contacts);
  router.get('/contacts/:userId/photo', validate(cardOptionsSchema), controller.contactPhoto);
  router.get('/unread', controller.unread);
  router.get('/search', validate(searchSchema), controller.search);
  router.get('/messages/:userId', validate(listMessagesSchema), controller.listMessages);
  router.post('/messages', validate(sendMessageSchema), controller.sendMessage);
  // Validate the query before reading up to 25 MB of body.
  router.post('/messages/attachment', validate(sendAttachmentSchema), rawAttachmentBody(), controller.sendAttachment);
  router.post('/messages/card', validate(sendCardSchema), controller.sendCard);
  router.get('/messages/:id/card', validate(messageIdSchema), controller.card);
  router.post('/messages/:userId/read', validate(markReadSchema), controller.markRead);
  router.get('/cards/options/:userId', validate(cardOptionsSchema), controller.cardOptions);
  router.get('/calls', validate(callHistorySchema), controller.calls);
  router.get('/ice-servers', controller.iceServers);

  return router;
}
