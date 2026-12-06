import type { Request, RequestHandler } from 'express';
import type { FindCaregiversService, Viewer } from './findCaregivers.service';
import { lastAddressSchema, listBookingsSchema, reviewsQuerySchema, searchSchema, slotsQuerySchema } from './findCaregivers.validators';

const viewer = (req: Request): Viewer => ({ userId: req.auth!.userId, role: req.auth!.role });
const id = (req: Request) => req.params.id as string;

/** Wraps a handler so a thrown/rejected error reaches the error middleware. */
const handle =
  (fn: (req: Request, res: Parameters<RequestHandler>[1]) => Promise<void>): RequestHandler =>
  (req, res, next) => {
    fn(req, res).catch(next);
  };

export class FindCaregiversController {
  constructor(private readonly service: FindCaregiversService) {}

  // --- Browsing -----------------------------------------------------------------------
  search = handle(async (req, res) => {
    // `validate` already checked the query; parsing again applies the coercions.
    const q = searchSchema.shape.query.parse(req.query);
    const professionals = await this.service.search(viewer(req), { q: q.q, service: q.service, favoritesOnly: q.favorites === 'true', limit: q.limit });
    res.json({ success: true, professionals });
  });

  detail = handle(async (req, res) => {
    res.json({ success: true, professional: await this.service.detail(viewer(req), id(req)) });
  });

  reviews = handle(async (req, res) => {
    const q = reviewsQuerySchema.shape.query.parse(req.query);
    res.json({ success: true, reviews: await this.service.reviews(viewer(req), id(req), q.limit, q.before ? new Date(q.before) : undefined) });
  });

  slots = handle(async (req, res) => {
    const q = slotsQuerySchema.shape.query.parse(req.query);
    res.json({ success: true, days: await this.service.slots(viewer(req), id(req), q.from, q.days) });
  });

  photo = handle(async (req, res) => {
    const photo = await this.service.photo(viewer(req), id(req));
    res.set({ 'Content-Type': photo.mimeType, 'Cache-Control': 'private, no-store', 'Content-Length': String(photo.data.length), 'X-Content-Type-Options': 'nosniff' });
    res.send(photo.data);
  });

  addFavorite = handle(async (req, res) => {
    await this.service.setFavorite(viewer(req), id(req), true);
    res.status(204).send();
  });

  removeFavorite = handle(async (req, res) => {
    await this.service.setFavorite(viewer(req), id(req), false);
    res.status(204).send();
  });

  // --- Own listing (professional) -------------------------------------------------------
  me = handle(async (req, res) => {
    res.json({ success: true, profile: await this.service.myProfile(viewer(req)) });
  });

  updateMe = handle(async (req, res) => {
    res.json({ success: true, profile: await this.service.updateMyProfile(viewer(req), req.body) });
  });

  setServices = handle(async (req, res) => {
    res.json({ success: true, profile: await this.service.setMyServices(viewer(req), req.body.services) });
  });

  setAvailability = handle(async (req, res) => {
    res.json({ success: true, profile: await this.service.setMyAvailability(viewer(req), req.body.slots) });
  });

  // --- Admin --------------------------------------------------------------------------
  verificationQueue = handle(async (req, res) => {
    res.json({ success: true, professionals: await this.service.verificationQueue(viewer(req)) });
  });

  setVerification = handle(async (req, res) => {
    res.json({ success: true, profile: await this.service.setVerification(viewer(req), id(req), req.body.verified) });
  });

  // --- Bookings -----------------------------------------------------------------------
  createBooking = handle(async (req, res) => {
    res.status(201).json({ success: true, booking: await this.service.createBooking(viewer(req), req.body) });
  });

  listBookings = handle(async (req, res) => {
    const q = listBookingsSchema.shape.query.parse(req.query);
    res.json({ success: true, bookings: await this.service.listBookings(viewer(req), q) });
  });

  lastAddress = handle(async (req, res) => {
    const q = lastAddressSchema.shape.query.parse(req.query);
    res.json({ success: true, address: await this.service.lastAddress(viewer(req), q.elderId) });
  });

  getBooking = handle(async (req, res) => {
    res.json({ success: true, booking: await this.service.getBooking(viewer(req), id(req)) });
  });

  updateBooking = handle(async (req, res) => {
    res.json({ success: true, booking: await this.service.updateBooking(viewer(req), id(req), req.body) });
  });

  reschedule = handle(async (req, res) => {
    res.json({ success: true, booking: await this.service.reschedule(viewer(req), id(req), req.body) });
  });

  cancel = handle(async (req, res) => {
    res.json({ success: true, booking: await this.service.cancel(viewer(req), id(req), req.body?.reason) });
  });

  complete = handle(async (req, res) => {
    res.json({ success: true, booking: await this.service.complete(viewer(req), id(req)) });
  });

  markPaid = handle(async (req, res) => {
    res.json({ success: true, booking: await this.service.markPaid(viewer(req), id(req)) });
  });

  review = handle(async (req, res) => {
    res.status(201).json({ success: true, review: await this.service.review(viewer(req), id(req), req.body) });
  });
}
