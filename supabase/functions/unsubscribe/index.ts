// One-click unsubscribe from offer emails (the link at the bottom of every offer email, and the List-Unsubscribe header).
// The link carries the buyer's id and a signed token; order and reminder emails are not affected.
import { admin, rpc, unsubscribeToken } from '../_shared/util.ts';

const page = (title: string, text: string, status = 200) =>
  new Response(
    `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title></head>
<body style="margin:0;background:#F5F7F2;font-family:Arial,Helvetica,sans-serif;color:#111814">
<div style="max-width:480px;margin:64px auto;background:#fff;border-radius:18px;padding:32px 28px;text-align:center">
<div style="font-size:40px">🌱</div><h1 style="font-size:22px;margin:12px 0 8px">${title}</h1>
<p style="color:#6B7B6B;font-size:15px;line-height:1.5;margin:0">${text}</p></div></body></html>`,
    { status, headers: { 'Content-Type': 'text/html; charset=utf-8' } },
  );

Deno.serve(async (req) => {
  const url = new URL(req.url);
  const user = url.searchParams.get('u') || '';
  const token = url.searchParams.get('t') || '';
  if (!/^[0-9a-f-]{36}$/.test(user) || !token) return page('Link not valid', 'This unsubscribe link is incomplete.', 400);
  const expected = await unsubscribeToken(user);
  let diff = expected.length ^ token.length;
  for (let i = 0; i < Math.min(expected.length, token.length); i++) diff |= expected.charCodeAt(i) ^ token.charCodeAt(i);
  if (diff !== 0) return page('Link not valid', 'This unsubscribe link is not valid.', 403);
  try {
    await rpc(admin(), 'unsubscribe_offers', { p_user: user });
  } catch (e) {
    console.error('unsubscribe failed', user, e);
    return page('Something went wrong', 'Please try again, or turn offers off in the Ecora app under Notifications.', 500);
  }
  return page("You're unsubscribed", 'You will no longer get offer emails from Ecora. Order updates still arrive, and you can turn offers back on in the app under Notifications.');
});
