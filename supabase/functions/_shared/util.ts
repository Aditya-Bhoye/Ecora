// Shared helpers for Ecora's Edge Functions.
import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2';

export const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

export const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });

export const fail = (message: string, status = 400) => json({ message }, status);

/** Service-role client: bypasses RLS, used for trusted server-side work only. */
export const admin = (): SupabaseClient =>
  createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

/** The signed-in user calling this function (from the Authorization header), or null. */
export async function caller(req: Request, db: SupabaseClient) {
  const token = (req.headers.get('Authorization') || '').replace(/^Bearer /, '');
  if (!token) return null;
  const { data } = await db.auth.getUser(token);
  return data.user ?? null;
}

/** Signed token for a buyer's one-click unsubscribe link (HMAC with the cron secret, so links can't be forged). */
export async function unsubscribeToken(userId: string) {
  const key = await crypto.subtle.importKey(
    'raw', new TextEncoder().encode(Deno.env.get('CRON_SECRET')!), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign'],
  );
  const mac = new Uint8Array(await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(`unsubscribe:${userId}`)));
  return btoa(String.fromCharCode(...mac)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

/** Unwraps a Postgres function result, turning raised exceptions into a 400 response message. */
export async function rpc<T = any>(db: SupabaseClient, fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await db.rpc(fn, args);
  if (error) throw new Error(error.message);
  return data as T;
}

// ---------- Cashfree ----------

export const cashfreeConfigured = () => !!(Deno.env.get('CASHFREE_APP_ID') && Deno.env.get('CASHFREE_SECRET_KEY'));
export const cashfreeEnv = () => (Deno.env.get('CASHFREE_ENV') === 'production' ? 'production' : 'sandbox');

/** Calls the Cashfree PG API (https://docs.cashfree.com/reference/pg-new-apis-endpoint). */
export async function cashfree(path: string, init: { method?: string; body?: unknown } = {}) {
  const base = cashfreeEnv() === 'production' ? 'https://api.cashfree.com/pg' : 'https://sandbox.cashfree.com/pg';
  const res = await fetch(`${base}${path}`, {
    method: init.method || 'GET',
    headers: {
      'x-client-id': Deno.env.get('CASHFREE_APP_ID')!,
      'x-client-secret': Deno.env.get('CASHFREE_SECRET_KEY')!,
      'x-api-version': '2023-08-01',
      'Content-Type': 'application/json',
    },
    body: init.body ? JSON.stringify(init.body) : undefined,
  });
  const data = await res.json().catch(() => ({}));
  return { ok: res.ok, status: res.status, data };
}

/**
 * Looks up the order with Cashfree and, if paid, marks it paid in our database (idempotent).
 * A payment that arrived after the order was cancelled (expired, or cancelled while paying) is refunded.
 */
export async function syncPayment(db: SupabaseClient, orderId: string) {
  const { ok, data } = await cashfree(`/orders/${orderId}`);
  if (!ok) return { paid: false, status: 'UNKNOWN' };
  if (data.order_status !== 'PAID') return { paid: false, status: data.order_status };
  const payments = await cashfree(`/orders/${orderId}/payments`);
  const success = Array.isArray(payments.data) ? payments.data.find((p: any) => p.payment_status === 'SUCCESS') : null;
  const res = await rpc(db, 'mark_order_paid', { p_order_id: orderId, p_payment_id: String(success?.cf_payment_id ?? data.cf_order_id) });
  if (res.order.orderStatus !== 'cancelled') return { paid: true, status: 'PAID' };
  if (res.refundNeeded) {
    await refundCancelledOrder(db, orderId, Number(res.order.amounts.total), 'Order was cancelled before the payment completed');
  }
  return { paid: false, refunded: true, status: 'REFUNDED' };
}

/**
 * Refunds the payment of a cancelled order and records it (cancelled + paid = refund pending).
 * The fixed refund id means a retry can never refund twice.
 */
export async function refundCancelledOrder(db: SupabaseClient, orderId: string, amount: number, note: string) {
  const id = `refund-${orderId}`;
  const res = await cashfree(`/orders/${orderId}/refunds`, {
    method: 'POST',
    body: { refund_amount: amount, refund_id: id, refund_note: note },
  });
  if (!res.ok && res.status !== 409) throw new Error(res.data?.message || 'Refund failed. Please try again.');
  return rpc(db, 'mark_order_refunded', { p_order_id: orderId, p_refund_id: id });
}
