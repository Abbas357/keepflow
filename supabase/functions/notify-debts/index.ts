// Cash Flow: tells the other person in a Debt Tracker, by push, about a debt
// recorded with their email address: when it is recorded, the day before it
// is due, on the day, and a few times while it is overdue.
//
// The app calls this after uploading debt lines, and once a day, with the
// ids of its Debt Tracker accounts and its own date. Only accounts the caller
// may write to are looked at. Someone is told only when the email saved for
// them belongs to a Cash Flow user with a phone registered for pushes.
//
// Each push goes once (debt_notices), and one person gets at most
// PER_SENDER pushes a day from one sender and PER_DAY in all. Nothing is
// ever sent by email. Needs the FIREBASE_SERVICE_ACCOUNT secret that
// notify-changes already uses; without it nothing is sent.

import { createClient } from 'npm:@supabase/supabase-js@2';
import { importPKCS8, SignJWT } from 'npm:jose@5';

const PER_SENDER = 3;
const PER_DAY = 6;
const MAX_ACCOUNTS = 50;

/// Days after the due date on which an overdue debt is pushed again.
const LATE = [1, 3, 7, 14, 30];

/// A debt recorded longer ago than this is not announced any more.
const RECORDED_WITHIN_DAYS = 3;

type Person = { id: string; account_id: string; name: string; email: string };
type Line = {
  id: string;
  person_id: string;
  kind: string;
  type: 'in' | 'out';
  amount: number | string;
  occurred_at: string;
  due_on: string | null;
  created_at: string;
};
type Lot = { line: Line; remaining: number };
type Notice = { account: string; line: Line; stage: string; title: string; body: string };

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const day = /^\d{4}-\d{2}-\d{2}$/;
const msPerDay = 86_400_000;

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });

  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
  const jwt = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
  const { data: auth } = await db.auth.getUser(jwt);
  const me = auth?.user;
  if (!me) return json({ error: 'Sign in first' }, 401);

  const serviceAccount = Deno.env.get('FIREBASE_SERVICE_ACCOUNT');
  if (!serviceAccount) return done(0);

  const body = await req.json().catch(() => ({}));
  const asked = (Array.isArray(body.account_ids) ? body.account_ids : [])
    .filter((id: unknown) => typeof id === 'string' && uuid.test(id))
    .slice(0, MAX_ACCOUNTS) as string[];
  if (asked.length === 0) return done(0);
  const today = todayOf(body.today);

  const { data: memberships } = await db
    .from('account_members')
    .select('account_id')
    .eq('user_id', me.id)
    .eq('status', 'active')
    .in('role', ['owner', 'editor'])
    .in('account_id', asked);
  const accounts = (memberships ?? []).map((m) => m.account_id as string);
  if (accounts.length === 0) return done(0);

  const people = await everyRow<Person>((from, to) =>
    db
      .from('people')
      .select('id, account_id, name, email')
      .in('account_id', accounts)
      .is('deleted_at', null)
      .neq('email', '')
      .order('id')
      .range(from, to)
  );
  if (!people.length) return done(0);

  const emails = [...new Set(people.map((p) => p.email.trim().toLowerCase()))];
  const { data: users } = await db.rpc('users_by_email', { p_emails: emails });
  const userOf = new Map<string, string>();
  for (const u of (users ?? []) as { id: string; email: string }[]) {
    if (u.id !== me.id) userOf.set(u.email, u.id);
  }
  const told = people.filter((p) => userOf.has(p.email.trim().toLowerCase()));
  if (told.length === 0) return done(0);

  const recipients = [...new Set(told.map((p) => userOf.get(p.email.trim().toLowerCase())!))];
  const { data: devices } = await db.from('push_devices').select('token, user_id').in('user_id', recipients);
  if (!devices?.length) return done(0);

  // Every line: a part payment missed here would remind someone who has paid.
  const lines = await everyRow<Line>((from, to) =>
    db
      .from('debt_entries')
      .select('id, person_id, kind, type, amount, occurred_at, due_on, created_at')
      .in('person_id', told.map((p) => p.id))
      .is('deleted_at', null)
      .order('occurred_at', { ascending: true })
      .order('created_at', { ascending: true })
      .order('id', { ascending: true })
      .range(from, to)
  );

  const from = senderName(me);
  const notices = new Map<string, Notice[]>();
  for (const person of told) {
    const own = lines.filter((l) => l.person_id === person.id);
    const list = noticesFor(person, own, today, from);
    // One email can be on more than one person.
    const recipient = userOf.get(person.email.trim().toLowerCase())!;
    if (list.length) notices.set(recipient, [...(notices.get(recipient) ?? []), ...list]);
  }
  if (notices.size === 0) return done(0);

  const since = new Date(Date.now() - msPerDay).toISOString();

  const account = JSON.parse(serviceAccount);
  const endpoint = `https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`;
  let accessToken: string | null = null;

  let sent = 0;
  const dead: string[] = [];
  for (const [recipient, list] of notices) {
    const phones = devices.filter((d) => d.user_id === recipient);
    if (phones.length === 0) continue;

    for (const n of list) {
      // Recorded first, so a second run at the same time sends nothing twice.
      const { data: claimed } = await db
        .from('debt_notices')
        .upsert(
          { account_id: n.account, entry_id: n.line.id, stage: n.stage, recipient, sender: me.id },
          { onConflict: 'entry_id,stage', ignoreDuplicates: true },
        )
        .select('id');
      if (!claimed?.length) continue;
      const claim = claimed[0].id as string;
      const giveBack = () => db.from('debt_notices').delete().eq('id', claim);

      // Counted after the claim, so runs at the same time keep to the limits too.
      const { data: counted } = await db
        .from('debt_notices')
        .select('sender')
        .eq('recipient', recipient)
        .gte('sent_at', since);
      const fromMe = (counted ?? []).filter((r) => r.sender === me.id).length;
      if (fromMe > PER_SENDER || (counted ?? []).length > PER_DAY) {
        await giveBack();
        break;
      }

      try {
        accessToken ??= await googleAccessToken(account);
      } catch (e) {
        console.error('Google sign-in', e);
        await giveBack();
        return done(sent);
      }
      let delivered = false;
      for (const device of phones) {
        const res = await fetch(endpoint, {
          method: 'POST',
          headers: { Authorization: `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
          body: JSON.stringify({
            message: {
              token: device.token,
              notification: { title: n.title, body: n.body },
              // No account id: the debt is not in their app, so a tap just opens it.
              data: { type: 'debt' },
              android: {
                priority: 'HIGH',
                notification: { channel_id: 'reminders', tag: `debt-${n.line.id}` },
              },
            },
          }),
        });
        if (res.ok) {
          sent++;
          delivered = true;
        } else {
          const text = await res.text();
          if (res.status === 404 || text.includes('UNREGISTERED')) dead.push(device.token);
          else console.error('FCM', res.status, text);
        }
      }
      // Tried again on a later run.
      if (!delivered) await giveBack();
    }
  }
  if (dead.length) await db.from('push_devices').delete().in('token', dead);
  return done(sent);
});

/// The same reply whatever happened, so a caller cannot learn from it
/// whether an email belongs to someone using Cash Flow.
function done(sent: number) {
  if (sent) console.log('notify-debts sent', sent);
  return json({ ok: true });
}

/// Every row, a page at a time: PostgREST gives at most 1000 at once.
async function everyRow<T>(
  page: (from: number, to: number) => PromiseLike<{ data: unknown[] | null; error: unknown }>,
): Promise<T[]> {
  const size = 1000;
  const rows: T[] = [];
  for (let at = 0; ; at += size) {
    const { data, error } = await page(at, at + size - 1);
    if (error) throw error;
    rows.push(...((data ?? []) as T[]));
    if (!data || data.length < size) return rows;
  }
}

/// The caller's date, if it is within a day of the server's, else the server's.
function todayOf(asked: unknown): Date {
  const utc = new Date();
  const server = Date.UTC(utc.getUTCFullYear(), utc.getUTCMonth(), utc.getUTCDate());
  if (typeof asked === 'string' && day.test(asked)) {
    const t = Date.parse(`${asked}T00:00:00Z`);
    if (!Number.isNaN(t) && Math.abs(t - server) <= msPerDay) return new Date(t);
  }
  return new Date(server);
}

function dayOf(s: string): Date {
  return new Date(Date.parse(`${s.substring(0, 10)}T00:00:00Z`));
}

function daysBetween(from: Date, to: Date) {
  return Math.round((to.getTime() - from.getTime()) / msPerDay);
}

/// What is still owed, oldest first: money that came back pays off the
/// oldest debt first. The same rule as lib/state/debts.dart in the app.
function openLots(lines: Line[]): { theyOwe: boolean; lots: Lot[] } {
  let gave = 0, got = 0;
  for (const l of lines) {
    if (l.type === 'out') gave += Number(l.amount);
    else got += Number(l.amount);
  }
  const balance = gave - got;
  if (Math.abs(balance) < 0.005) return { theyOwe: false, lots: [] };
  const theyOwe = balance > 0;
  let paid = theyOwe ? got : gave;
  const lots: Lot[] = [];
  for (const l of lines.filter((l) => (l.type === 'out') === theyOwe)) {
    const amount = Number(l.amount);
    if (paid >= amount - 0.005) {
      paid -= amount;
      continue;
    }
    lots.push({ line: l, remaining: amount - Math.max(paid, 0) });
    paid = 0;
  }
  return { theyOwe, lots };
}

function noticesFor(person: Person, lines: Line[], today: Date, from: string): Notice[] {
  const { theyOwe, lots } = openLots(lines);
  const out: Notice[] = [];
  for (const { line, remaining } of lots) {
    const due = line.due_on ? dayOf(line.due_on) : null;
    const when = due ? showDay(due) : null;
    if (daysBetween(dayOf(line.created_at), today) <= RECORDED_WITHIN_DAYS) {
      const body = theyOwe
        ? `${from} recorded lending you ${money(line.amount)}${when ? `, due back on ${when}` : ''}.`
        : `${from} recorded borrowing ${money(line.amount)} from you${when ? `, to return by ${when}` : ''}.`;
      out.push({ account: person.account_id, line, stage: 'recorded', title: 'Debt recorded', body });
    }
    // Reminders only go to someone who owes: the lender is not chased.
    if (!theyOwe || !due) continue;
    const left = daysBetween(today, due);
    const sum = money(remaining);
    let stage: string | null = null;
    let body = '';
    if (left === 1) {
      stage = 'before';
      body = `Reminder from ${from}: ${sum} is due back tomorrow.`;
    } else if (left === 0) {
      stage = 'due';
      body = `Reminder from ${from}: ${sum} is due back today.`;
    } else if (left < 0) {
      const late = LATE.filter((d) => d <= -left).pop();
      if (late !== undefined && -left < 60) {
        stage = `late_${late}`;
        body = `Reminder from ${from}: ${sum} was due back on ${when}.`;
      }
    }
    if (stage) out.push({ account: person.account_id, line, stage, title: 'Debt reminder', body });
  }
  return out;
}

function senderName(user: { email?: string; user_metadata?: Record<string, unknown> }) {
  const meta = user.user_metadata ?? {};
  const name = String(meta.full_name ?? meta.name ?? '').trim();
  return name || user.email || 'Someone';
}

/// No currency symbol: each person picks their own in the app.
function money(v: number | string) {
  return Number(v).toLocaleString('en-US', { maximumFractionDigits: 2 });
}

function showDay(d: Date) {
  return d.toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' });
}

/// An OAuth token for the FCM API, from the service account's key.
async function googleAccessToken(account: { client_email: string; private_key: string }) {
  const key = await importPKCS8(account.private_key, 'RS256');
  const assertion = await new SignJWT({ scope: 'https://www.googleapis.com/auth/firebase.messaging' })
    .setProtectedHeader({ alg: 'RS256', typ: 'JWT' })
    .setIssuer(account.client_email)
    .setAudience('https://oauth2.googleapis.com/token')
    .setIssuedAt()
    .setExpirationTime('1h')
    .sign(key);
  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }),
  });
  const body = await res.json();
  if (!body.access_token) throw new Error(`Google token: ${JSON.stringify(body)}`);
  return body.access_token as string;
}
