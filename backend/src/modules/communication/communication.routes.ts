import { Router } from 'express';
import { authenticate } from '../../common/middleware/authenticate';
import { requireRole } from '../../common/middleware/authorize';
import { validate } from '../../common/middleware/validate';
import type { CommunicationController } from './communication.controller';
import { callHistorySchema, listMessagesSchema, markReadSchema, sendMessageSchema } from './communication.validators';

/** Family communication REST API. Calls themselves are set up over Socket.IO (communication.gateway.ts). */
export function communicationRoutes(controller: CommunicationController, accessSecret: string): Router {
  const router = Router();
  router.use(authenticate(accessSecret));
  router.use(requireRole('ELDER', 'CAREGIVER'));

  router.get('/contacts', controller.contacts);
  router.get('/unread', controller.unread);
  router.get('/messages/:userId', validate(listMessagesSchema), controller.listMessages);
  router.post('/messages', validate(sendMessageSchema), controller.sendMessage);
  router.post('/messages/:userId/read', validate(markReadSchema), controller.markRead);
  router.get('/calls', validate(callHistorySchema), controller.calls);
  router.get('/ice-servers', controller.iceServers);

  return router;
}
