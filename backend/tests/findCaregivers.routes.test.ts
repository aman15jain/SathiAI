import request from 'supertest';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { addDays, dayKey } from '../src/common/utils/dateRange';
import { signAccessToken } from '../src/common/utils/tokens';
import { BookingReminderService } from '../src/modules/findCaregivers/bookingReminder.service';
import { buildTestApp, testJwtConfig } from './helpers/buildTestApp';

const elder = { email: 'elder@example.com', password: 'correct-horse-1', role: 'ELDER', fullName: 'Grandma Rose' };
const caregiver = { email: 'caregiver@example.com', password: 'correct-horse-2', role: 'CAREGIVER', fullName: 'Alex' };
const stranger = { email: 'stranger@example.com', password: 'correct-horse-3', role: 'CAREGIVER', fullName: 'Sam' };
const pro = { email: 'priya@example.com', password: 'correct-horse-4', role: 'PROFESSIONAL', fullName: 'Priya Sharma' };

const token = (sub: string, role: string) => signAccessToken({ sub, role }, testJwtConfig.accessSecret, testJwtConfig.accessTtlSeconds);
const auth = (t: string) => ({ Authorization: `Bearer ${t}` });

/** Every day of the week at 9:00, 11:00 and 13:00. */
const everyDay = [0, 1, 2, 3, 4, 5, 6].flatMap((weekday) => [540, 660, 780].map((startMinute) => ({ weekday, startMinute })));

async function setup() {
  const ctx = buildTestApp();
  const { app } = ctx;
  const reg = async (u: typeof elder) => (await request(app).post('/api/auth/register').send(u)).body;
  const e = await reg(elder);
  const c = await reg(caregiver);
  const s = await reg(stranger);
  const p = await reg(pro);
  const invite = await request(app).post('/api/family/links').set(auth(c.accessToken)).send({ email: elder.email });
  await request(app).patch(`/api/family/links/${invite.body.link.id}/accept`).set(auth(e.accessToken)).send();
  const admin = await ctx.auth.createUser({ email: 'admin@example.com', passwordHash: 'x', role: 'ADMIN', fullName: 'Admin' });
  return {
    ...ctx,
    elderId: e.user.id as string,
    elderToken: e.accessToken as string,
    caregiverToken: c.accessToken as string,
    strangerToken: s.accessToken as string,
    proId: p.user.id as string,
    proToken: p.accessToken as string,
    adminToken: token(admin.id, 'ADMIN'),
  };
}

/** A professional with a complete, published and verified listing. */
async function publishedSetup() {
  const ctx = await setup();
  const { app, proToken, adminToken, proId } = ctx;
  await request(app)
    .patch('/api/professionals/me')
    .set(auth(proToken))
    .send({ headline: 'Elder Care Specialist', about: 'Five years caring for seniors.', city: 'Delhi', hourlyRate: 500, yearsExperience: 5, primaryService: 'ELDER_CARE', serviceTypes: ['ELDER_CARE', 'NURSING'], skills: ['Medication Support', 'Daily Assistance'], phone: '+91 98765 43210' });
  await request(app)
    .put('/api/professionals/me/services')
    .set(auth(proToken))
    .send({ services: [{ title: 'Personal Care', description: 'Bathing, grooming, hygiene support' }, { title: 'Companionship', description: null }] });
  await request(app).put('/api/professionals/me/availability').set(auth(proToken)).send({ slots: everyDay });
  expect((await request(app).patch('/api/professionals/me').set(auth(proToken)).send({ isListed: true })).status).toBe(200);
  expect((await request(app).patch(`/api/professionals/${proId}/verification`).set(auth(adminToken)).send({ verified: true })).status).toBe(200);
  const detail = await request(app).get(`/api/professionals/${proId}`).set(auth(ctx.elderToken));
  return { ...ctx, services: detail.body.professional.services as { id: string; title: string }[] };
}

const tomorrow = () => dayKey(addDays(new Date(), 1));

afterEach(() => {
  vi.useRealTimers();
});

describe('Find Caregivers: listings', () => {
  it('hides a new professional until they publish a complete profile and an admin verifies it', async () => {
    const { app, elderToken, proToken, proId, adminToken } = await setup();

    const mine = await request(app).get('/api/professionals/me').set(auth(proToken));
    expect(mine.status).toBe(200);
    expect(mine.body.profile).toMatchObject({ fullName: 'Priya Sharma', isListed: false, verified: false, visibleToFamilies: false });
    expect(mine.body.profile.missing).toEqual(expect.arrayContaining(['headline', 'hourlyRate', 'availability', 'serviceTypes', 'city']));

    // Can't publish an incomplete profile.
    const early = await request(app).patch('/api/professionals/me').set(auth(proToken)).send({ isListed: true });
    expect(early.status).toBe(400);

    await request(app).patch('/api/professionals/me').set(auth(proToken)).send({ headline: 'Nurse', city: 'Delhi', hourlyRate: 450, serviceTypes: ['NURSING'] });
    await request(app).put('/api/professionals/me/availability').set(auth(proToken)).send({ slots: everyDay });
    expect((await request(app).patch('/api/professionals/me').set(auth(proToken)).send({ isListed: true })).status).toBe(200);

    // Listed but not verified: still invisible to families.
    expect((await request(app).get('/api/professionals').set(auth(elderToken))).body.professionals).toEqual([]);
    expect((await request(app).get(`/api/professionals/${proId}`).set(auth(elderToken))).status).toBe(404);

    const queue = await request(app).get('/api/professionals/verification-queue').set(auth(adminToken));
    expect(queue.body.professionals.map((p: { id: string }) => p.id)).toContain(proId);
    // Only an admin verifies.
    expect((await request(app).patch(`/api/professionals/${proId}/verification`).set(auth(proToken)).send({ verified: true })).status).toBe(403);
    expect((await request(app).patch(`/api/professionals/${proId}/verification`).set(auth(adminToken)).send({ verified: true })).status).toBe(200);

    const list = await request(app).get('/api/professionals').set(auth(elderToken));
    expect(list.body.professionals).toHaveLength(1);
    expect(list.body.professionals[0]).toMatchObject({ id: proId, fullName: 'Priya Sharma', verified: true, hourlyRatePaise: 45000, rating: { average: null, count: 0 }, isFavorite: false, bookable: true });
  });

  it('searches by name, skill and city, and filters by service type', async () => {
    const { app, elderToken, proId } = await publishedSetup();
    const ids = async (query: string) => (await request(app).get(`/api/professionals${query}`).set(auth(elderToken))).body.professionals.map((p: { id: string }) => p.id);
    expect(await ids('?q=priya')).toEqual([proId]);
    expect(await ids('?q=medication%20support')).toEqual([proId]);
    expect(await ids('?q=delhi')).toEqual([proId]);
    expect(await ids('?q=mumbai')).toEqual([]);
    expect(await ids('?service=NURSING')).toEqual([proId]);
    expect(await ids('?service=PHYSIOTHERAPY')).toEqual([]);
    expect((await request(app).get('/api/professionals?service=SPACE').set(auth(elderToken))).status).toBe(400);
  });

  it('saves and unsaves a favourite per user', async () => {
    const { app, elderToken, caregiverToken, proId } = await publishedSetup();
    expect((await request(app).put(`/api/professionals/${proId}/favorite`).set(auth(elderToken))).status).toBe(204);
    const fav = await request(app).get('/api/professionals?favorites=true').set(auth(elderToken));
    expect(fav.body.professionals.map((p: { id: string; isFavorite: boolean }) => [p.id, p.isFavorite])).toEqual([[proId, true]]);
    // Another user's favourites are their own.
    expect((await request(app).get('/api/professionals?favorites=true').set(auth(caregiverToken))).body.professionals).toEqual([]);
    expect((await request(app).delete(`/api/professionals/${proId}/favorite`).set(auth(elderToken))).status).toBe(204);
    expect((await request(app).get('/api/professionals?favorites=true').set(auth(elderToken))).body.professionals).toEqual([]);
  });

  it('keeps professionals out of elder data and family browsing endpoints', async () => {
    const { app, proToken, elderId } = await publishedSetup();
    expect((await request(app).get(`/api/medicines?elderId=${elderId}`).set(auth(proToken))).status).toBe(403);
    expect((await request(app).get('/api/professionals').set(auth(proToken))).status).toBe(403);
    expect((await request(app).post('/api/family/links').set(auth(proToken)).send({ email: elder.email })).status).toBe(403);
  });
});

describe('Find Caregivers: bookings', () => {
  it('books a free slot for the elder, prices it, notifies the professional and blocks the slot', async () => {
    const { app, elderToken, elderId, proId, proToken, services, notifications, audit } = await publishedSetup();
    const date = tomorrow();

    const slots = await request(app).get(`/api/professionals/${proId}/slots?from=${date}&days=1`).set(auth(elderToken));
    expect(slots.status).toBe(200);
    expect(slots.body.days[0].slots.map((s: { startMinute: number; available: boolean }) => [s.startMinute, s.available])).toEqual([
      [540, true],
      [660, true],
      [780, true],
    ]);

    const res = await request(app)
      .post('/api/care-bookings')
      .set(auth(elderToken))
      .send({ professionalId: proId, serviceId: services[0]!.id, date, startMinute: 540, address: 'D-203, Sector 45, Gurgaon, Haryana' });
    expect(res.status).toBe(201);
    expect(res.body.booking).toMatchObject({
      professionalId: proId,
      elderId,
      serviceTitle: 'Personal Care',
      serviceDescription: 'Bathing, grooming, hygiene support',
      status: 'CONFIRMED',
      paymentMethod: 'DIRECT',
      paymentStatus: 'UNPAID',
      hourlyRatePaise: 50000,
      totalPaise: 50000,
      professionalName: 'Priya Sharma',
      can: { cancel: true, reschedule: true, edit: true, complete: false, markPaid: false, review: false },
    });
    expect(new Date(res.body.booking.endAt).getTime() - new Date(res.body.booking.startAt).getTime()).toBe(60 * 60_000);
    expect([...notifications.notifications.values()].some((n) => n.recipientId === proId && n.type === 'CARE_BOOKING')).toBe(true);
    expect(audit.entries.some((e) => e.action === 'CARE_BOOKING_CREATED')).toBe(true);

    const after = await request(app).get(`/api/professionals/${proId}/slots?from=${date}&days=1`).set(auth(elderToken));
    expect(after.body.days[0].slots[0]).toMatchObject({ startMinute: 540, available: false });

    const again = await request(app).post('/api/care-bookings').set(auth(elderToken)).send({ professionalId: proId, serviceId: services[0]!.id, date, startMinute: 540, address: 'Somewhere else 1' });
    expect(again.status).toBe(409);

    // The professional sees it too, with their own actions.
    const theirs = await request(app).get('/api/care-bookings?scope=upcoming').set(auth(proToken));
    expect(theirs.body.bookings).toHaveLength(1);
    expect(theirs.body.bookings[0].can).toMatchObject({ cancel: true, reschedule: false, markPaid: true });
  });

  it('rejects times outside the weekly slots, too soon, and a service the caregiver does not offer', async () => {
    const { app, elderToken, proId, services } = await publishedSetup();
    const base = { professionalId: proId, serviceId: services[0]!.id, address: 'D-203, Sector 45' };
    expect((await request(app).post('/api/care-bookings').set(auth(elderToken)).send({ ...base, date: tomorrow(), startMinute: 600 })).status).toBe(400);
    expect((await request(app).post('/api/care-bookings').set(auth(elderToken)).send({ ...base, date: dayKey(addDays(new Date(), -1)), startMinute: 540 })).status).toBe(400);
    expect((await request(app).post('/api/care-bookings').set(auth(elderToken)).send({ ...base, date: tomorrow(), startMinute: 540, serviceId: crypto.randomUUID() })).status).toBe(400);
    // Two services offered: the family has to choose one.
    expect((await request(app).post('/api/care-bookings').set(auth(elderToken)).send({ ...base, serviceId: undefined, date: tomorrow(), startMinute: 540 })).status).toBe(400);
  });

  it('lets a linked caregiver book for their elder, and nobody else', async () => {
    const { app, caregiverToken, strangerToken, elderToken, elderId, proId, services, notifications } = await publishedSetup();
    const body = { professionalId: proId, serviceId: services[1]!.id, date: tomorrow(), startMinute: 660, address: '12 MG Road, Delhi' };

    expect((await request(app).post('/api/care-bookings').set(auth(caregiverToken)).send(body)).status).toBe(400); // which elder?
    expect((await request(app).post('/api/care-bookings').set(auth(strangerToken)).send({ ...body, elderId })).status).toBe(403);
    const ok = await request(app).post('/api/care-bookings').set(auth(caregiverToken)).send({ ...body, elderId });
    expect(ok.status).toBe(201);
    expect(ok.body.booking).toMatchObject({ elderId, bookedByName: 'Alex', serviceTitle: 'Companionship' });
    // The elder is told a visit was booked for them, and sees it.
    expect([...notifications.notifications.values()].some((n) => n.recipientId === elderId && n.title.includes('booked for you'))).toBe(true);
    expect((await request(app).get('/api/care-bookings').set(auth(elderToken))).body.bookings).toHaveLength(1);

    // Not visible to an unlinked caregiver, by list or by id.
    expect((await request(app).get(`/api/care-bookings/${ok.body.booking.id}`).set(auth(strangerToken))).status).toBe(404);
    expect((await request(app).get(`/api/care-bookings?elderId=${elderId}`).set(auth(strangerToken))).status).toBe(403);
    expect((await request(app).get('/api/care-bookings').set(auth(strangerToken))).body.bookings).toEqual([]);

    // Prefill for the next booking.
    expect((await request(app).get(`/api/care-bookings/last-address?elderId=${elderId}`).set(auth(caregiverToken))).body.address).toBe('12 MG Road, Delhi');
  });

  it('reschedules, changes the address and cancels; the professional can cancel too but not reschedule', async () => {
    const { app, elderToken, proToken, proId, services, elderId, notifications } = await publishedSetup();
    const created = await request(app).post('/api/care-bookings').set(auth(elderToken)).send({ professionalId: proId, serviceId: services[0]!.id, date: tomorrow(), startMinute: 540, address: 'Old address 1' });
    const id = created.body.booking.id as string;

    const moved = await request(app).post(`/api/care-bookings/${id}/reschedule`).set(auth(elderToken)).send({ date: tomorrow(), startMinute: 780 });
    expect(moved.status).toBe(200);
    expect(moved.body.booking.startAt).not.toBe(created.body.booking.startAt);
    expect((await request(app).post(`/api/care-bookings/${id}/reschedule`).set(auth(proToken)).send({ date: tomorrow(), startMinute: 660 })).status).toBe(403);

    const edited = await request(app).patch(`/api/care-bookings/${id}`).set(auth(elderToken)).send({ address: 'New address 22' });
    expect(edited.body.booking.address).toBe('New address 22');

    const cancelled = await request(app).post(`/api/care-bookings/${id}/cancel`).set(auth(proToken)).send({ reason: 'Unwell today' });
    expect(cancelled.status).toBe(200);
    expect(cancelled.body.booking).toMatchObject({ status: 'CANCELLED', cancelReason: 'Unwell today' });
    expect([...notifications.notifications.values()].some((n) => n.recipientId === elderId && n.title === 'Booking cancelled')).toBe(true);
    // Cancelled: nothing more can change, and the slot is free again.
    expect((await request(app).post(`/api/care-bookings/${id}/cancel`).set(auth(elderToken)).send({})).status).toBe(409);
    const slots = await request(app).get(`/api/professionals/${proId}/slots?from=${tomorrow()}&days=1`).set(auth(elderToken));
    expect(slots.body.days[0].slots.every((s: { available: boolean }) => s.available)).toBe(true);
  });

  it('completes after the visit starts, records payment and takes one review from the family', async () => {
    const { app, elderToken, proToken, proId, elderId, services } = await publishedSetup();
    const created = await request(app).post('/api/care-bookings').set(auth(elderToken)).send({ professionalId: proId, serviceId: services[0]!.id, date: tomorrow(), startMinute: 540, address: 'D-203, Sector 45' });
    const id = created.body.booking.id as string;

    expect((await request(app).post(`/api/care-bookings/${id}/complete`).set(auth(proToken))).status).toBe(409); // not started
    expect((await request(app).post(`/api/care-bookings/${id}/review`).set(auth(elderToken)).send({ rating: 5 })).status).toBe(409); // not completed
    expect((await request(app).post(`/api/care-bookings/${id}/paid`).set(auth(elderToken))).status).toBe(403); // only the professional

    // Jump to 10 minutes into the visit (only Date is faked; tokens are re-signed at that time).
    vi.useFakeTimers({ toFake: ['Date'] });
    vi.setSystemTime(new Date(new Date(created.body.booking.startAt).getTime() + 10 * 60_000));
    const proNow = token(proId, 'PROFESSIONAL');
    const elderNow = token(elderId, 'ELDER');

    expect((await request(app).post(`/api/care-bookings/${id}/cancel`).set(auth(elderNow)).send({})).status).toBe(409); // already started
    const done = await request(app).post(`/api/care-bookings/${id}/complete`).set(auth(proNow));
    expect(done.status).toBe(200);
    expect(done.body.booking.status).toBe('COMPLETED');
    const paid = await request(app).post(`/api/care-bookings/${id}/paid`).set(auth(proNow));
    expect(paid.body.booking).toMatchObject({ paymentStatus: 'PAID' });

    expect((await request(app).post(`/api/care-bookings/${id}/review`).set(auth(elderNow)).send({ rating: 6 })).status).toBe(400);
    const review = await request(app).post(`/api/care-bookings/${id}/review`).set(auth(elderNow)).send({ rating: 4, comment: 'Kind and punctual.' });
    expect(review.status).toBe(201);
    expect(review.body.review).toMatchObject({ rating: 4, authorName: 'Grandma Rose' });
    expect((await request(app).post(`/api/care-bookings/${id}/review`).set(auth(elderNow)).send({ rating: 5 })).status).toBe(409);
    expect((await request(app).post(`/api/care-bookings/${id}/review`).set(auth(proNow)).send({ rating: 5 })).status).toBe(403);

    const detail = await request(app).get(`/api/professionals/${proId}`).set(auth(elderNow));
    expect(detail.body.professional.rating).toEqual({ average: 4, count: 1 });
    expect(detail.body.professional.reviews[0]).toMatchObject({ rating: 4, comment: 'Kind and punctual.' });
  });
});

describe('Find Caregivers: visit reminders', () => {
  it('reminds the elder, the booker and the professional once, 30 minutes ahead', async () => {
    const { app, caregiverToken, elderId, proId, services, findCaregivers, notifications } = await publishedSetup();
    const created = await request(app).post('/api/care-bookings').set(auth(caregiverToken)).send({ professionalId: proId, elderId, serviceId: services[0]!.id, date: tomorrow(), startMinute: 540, address: 'D-203, Sector 45' });
    const start = new Date(created.body.booking.startAt);
    const reminders = new BookingReminderService(findCaregivers, { notify: (n) => notifications.create(n) });
    const before = notifications.notifications.size;

    expect(await reminders.sweep(new Date(start.getTime() - 45 * 60_000))).toBe(0);
    expect(await reminders.sweep(new Date(start.getTime() - 25 * 60_000))).toBe(1);
    const sent = [...notifications.notifications.values()].slice(before);
    expect(new Set(sent.map((n) => n.recipientId)).size).toBe(3); // elder, caregiver who booked, professional
    expect(await reminders.sweep(new Date(start.getTime() - 20 * 60_000))).toBe(0); // only once
  });
});
