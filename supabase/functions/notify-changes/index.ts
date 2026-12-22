// KeepFlow: tells the others in a shared category that someone changed something there, by a
// push through Firebase Cloud Messaging (HTTP v1).
//
// The app calls this after it uploads changes, with the top categories they were in:
// { "account_ids": [...], "note_account_ids": [...] }, the second being those of the first where
// a note was changed. Only a category the caller owns or edits counts, and a member who turned
// its notices off is not told. The push names the person and the category, never what was
// changed: no title and no words of a note reach this function or leave it.
//
// Needs one secret, FIREBASE_SERVICE_ACCOUNT: the JSON key of a Firebase service account
// (Firebase console, Project settings, Service accounts, Generate new private key). Without
// it the function sends nothing.

import { createClient } from 'npm:@supabase/supabase-js@2';
import { importPKCS8, SignJWT } from 'npm:jose@5';

import { ids, listeners, message } from './message.ts';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });

  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
  const jwt = (req.headers.get('Authorization') ?? '').replace(/^Bearer\s+/i, '');
  const { data: auth } = await db.auth.getUser(jwt);
  const me = auth?.user;
  if (!me) return json({ error: 'Sign in first' }, 401);

  const serviceAccount = Deno.env.get('FIREBASE_SERVICE_ACCOUNT');
  if (!serviceAccount) return json({ sent: 0, reason: 'FIREBASE_SERVICE_ACCOUNT is not set' });

  const asked = await req.json().catch(() => null);
  const wanted = ids(asked?.account_ids);
  if (wanted.length === 0) return json({ sent: 0 });
  const withNotes = new Set(ids(asked?.note_account_ids));

  // Only where the caller may write: a viewer changes nothing, so has nothing to tell.
  const { data: mine } = await db
    .from('account_members')
    .select('account_id')
    .in('account_id', wanted)
    .eq('user_id', me.id)
    .eq('status', 'active')
    .in('role', ['owner', 'editor']);
  const accountIds = (mine ?? []).map((m) => m.account_id as string);
  if (accountIds.length === 0) return json({ sent: 0 });

  // Without 0007_together.sql there is no notice_mutes: nobody has muted anything.
  const [{ data: accounts }, { data: members }, { data: profile }, { data: mutes }] = await Promise.all([
    db.from('accounts').select('id, name').in('id', accountIds).is('deleted_at', null).is('trashed_at', null),
    db.from('account_members')
      .select('account_id, user_id')
      .in('account_id', accountIds)
      .eq('status', 'active')
      .neq('user_id', me.id),
    db.from('profiles').select('display_name').eq('id', me.id).maybeSingle(),
    db.from('notice_mutes').select('account_id, user_id').in('account_id', accountIds).eq('muted', true),
  ]);
  const to = listeners(members ?? [], mutes ?? []);
  const people = [...new Set([...to.values()].flatMap((s) => [...s]))];
  if (people.length === 0 || !accounts?.length) return json({ sent: 0 });

  const { data: devices } = await db.from('push_devices').select('token, user_id').in('user_id', people);
  if (!devices?.length) return json({ sent: 0 });

  const name = (profile?.display_name as string | undefined)?.trim() || 'Someone';
  const key = JSON.parse(serviceAccount);
  const accessToken = await googleAccessToken(key);
  const endpoint = `https://fcm.googleapis.com/v1/projects/${key.project_id}/messages:send`;

  let sent = 0;
  const dead: string[] = [];
  for (const account of accounts) {
    const others = to.get(account.id);
    for (const device of devices.filter((d) => others?.has(d.user_id))) {
      const res = await fetch(endpoint, {
        method: 'POST',
        headers: { Authorization: `Bearer ${accessToken}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          message: message({
            token: device.token,
            accountId: account.id,
            category: account.name,
            person: name,
            aNote: withNotes.has(account.id),
          }),
        }),
      });
      if (res.ok) {
        sent++;
      } else {
        const text = await res.text();
        // The phone uninstalled the app or the token expired: forget it.
        if (res.status === 404 || text.includes('UNREGISTERED')) dead.push(device.token);
        else console.error('FCM', res.status);
      }
    }
  }
  if (dead.length) await db.from('push_devices').delete().in('token', dead);
  return json({ sent });
});

/** An OAuth token for the FCM API, from the service account's key. */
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
  if (!body.access_token) throw new Error('Google refused the service account key');
  return body.access_token as string;
}
