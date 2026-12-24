// Delivers queued emails (email_outbox) through Gmail SMTP. Triggered every minute by pg_cron.
// Kinds: order_confirmed, order_shipped, order_delivered, order_cancelled, cart_reminder,
// price_drop, back_in_stock, restock, and the offer emails welcome_offer, wishlist_nudge, offer_campaign
// (offer emails carry a one-click unsubscribe link).
import nodemailer from 'npm:nodemailer@6.9.16';
import { admin, json, rpc, unsubscribeToken } from '../_shared/util.ts';

const BRAND = '#008A45';
const INK = '#111814';
const MUTED = '#6B7B6B';
const LOGO = () => `${Deno.env.get('SUPABASE_URL')}/storage/v1/object/public/product-images/brand/ecora-logo.png`;

const esc = (s: unknown) =>
  String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);
const inr = (n: unknown) => `₹${Number(n ?? 0).toLocaleString('en-IN', { maximumFractionDigits: 2 })}`;
const shortId = (id: string) => `#${id.slice(-8).toUpperCase()}`;
const firstName = (name: string) => (name || 'there').split(' ')[0];

/** Banner for an email type, uploaded by tools/deploy.js from tools/email-art; checked once per run, skipped when missing. */
const ART: Record<string, string | null> = {};
async function artFor(kind: string) {
  if (!(kind in ART)) {
    const base = `${Deno.env.get('SUPABASE_URL')}/storage/v1/object/public/product-images/brand/email/${kind}`;
    ART[kind] = null;
    for (const url of [`${base}.png`, `${base}.jpg`]) {
      if (await fetch(url, { method: 'HEAD' }).then((r) => r.ok).catch(() => false)) {
        ART[kind] = url;
        break;
      }
    }
  }
  return ART[kind];
}
let banner: string | null = null; // the current email's banner, set before render()

function layout(title: string, intro: string, body: string, unsubscribe?: string) {
  return `<!doctype html><html><body style="margin:0;background:#F5F7F2;font-family:Arial,Helvetica,sans-serif;color:${INK}">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background:#F5F7F2;padding:24px 12px"><tr><td align="center">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#ffffff;border-radius:18px;overflow:hidden">
  <tr><td style="background:${BRAND};padding:20px 24px">
    <table role="presentation" cellpadding="0" cellspacing="0"><tr>
      <td><img src="${LOGO()}" width="40" height="40" alt="Ecora" style="display:block;border-radius:10px"></td>
      <td style="padding-left:12px;color:#fff;font-size:22px;font-weight:bold">Ecora</td>
    </tr></table>
  </td></tr>
  ${banner ? `<tr><td style="padding:0"><img src="${banner}" width="560" alt="" style="display:block;width:100%;height:auto"></td></tr>` : ''}
  <tr><td style="padding:28px 24px 8px">
    <h1 style="margin:0 0 8px;font-size:22px;line-height:1.3">${title}</h1>
    <p style="margin:0;color:${MUTED};font-size:15px;line-height:1.5">${intro}</p>
  </td></tr>
  <tr><td style="padding:8px 24px 28px">${body}</td></tr>
  <tr><td style="padding:16px 24px;background:#F0F5EC;color:${MUTED};font-size:12px;line-height:1.5">
    Ecora · Shop sustainably. Live responsibly.<br>You're receiving this because you have an Ecora account.${unsubscribe
      ? `<br><a href="${unsubscribe}" style="color:${MUTED}">Unsubscribe from offers</a> (order updates still arrive)` : ''}
  </td></tr>
</table></td></tr></table></body></html>`;
}

function itemsTable(items: { image?: string; title: string; qty: number; price: number }[]) {
  const rows = items.map((i) => `<tr>
    <td style="padding:10px 0;border-top:1px solid #E6ECE2;width:64px">
      ${i.image ? `<img src="${esc(i.image)}" width="56" height="56" style="display:block;border-radius:10px;object-fit:cover" alt="">` : ''}
    </td>
    <td style="padding:10px 10px;border-top:1px solid #E6ECE2;font-size:14px">${esc(i.title)}<br><span style="color:${MUTED}">Qty ${i.qty}</span></td>
    <td style="padding:10px 0;border-top:1px solid #E6ECE2;font-size:14px;text-align:right;white-space:nowrap">${inr(i.price * i.qty)}</td>
  </tr>`).join('');
  return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin-top:12px">${rows}</table>`;
}

function totals(o: any) {
  const row = (k: string, v: string, bold = false) =>
    `<tr><td style="padding:4px 0;font-size:14px;${bold ? 'font-weight:bold' : `color:${MUTED}`}">${k}</td>
         <td style="padding:4px 0;font-size:14px;text-align:right;${bold ? 'font-weight:bold' : ''}">${v}</td></tr>`;
  return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin-top:8px;border-top:2px solid ${INK}">
    ${row('Subtotal', inr(o.amounts.subtotal))}
    ${row('Delivery', Number(o.amounts.shipping) === 0 ? 'FREE' : inr(o.amounts.shipping))}
    ${row('Total', inr(o.amounts.total), true)}
  </table>`;
}

function address(a: any) {
  if (!a) return '';
  return `<div style="margin-top:18px;padding:14px;background:#F5F7F2;border-radius:12px;font-size:14px;line-height:1.5">
    <b>Delivering to</b><br>${esc(a.fullName)} · ${esc(a.phone)}<br>
    ${esc(a.line1)}${a.line2 ? `, ${esc(a.line2)}` : ''}<br>${esc(a.city)}, ${esc(a.state)} - ${esc(a.pincode)}
  </div>`;
}

const note = (text: string) =>
  `<p style="margin:18px 0 0;font-size:14px;color:${MUTED};line-height:1.5">${text}</p>`;

/** One product as a card: photo, title, price (with the old price struck through when given). */
function productCard(prod: any, oldPrice?: number) {
  const img = prod.images?.[0];
  const was = oldPrice && Number(oldPrice) > Number(prod.price)
    ? ` <span style="color:${MUTED};text-decoration:line-through;font-weight:normal">${inr(oldPrice)}</span>` : '';
  return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin-top:12px;border:1px solid #E6ECE2;border-radius:14px">
    <tr><td style="padding:12px;width:88px">${img ? `<img src="${esc(img)}" width="80" height="80" style="display:block;border-radius:12px;object-fit:cover" alt="">` : ''}</td>
    <td style="padding:12px 12px 12px 0;font-size:15px;line-height:1.4">${esc(prod.title)}<br><b style="font-size:17px">${inr(prod.price)}</b>${was}</td></tr>
  </table>`;
}

const OFFER_KINDS = new Set(['welcome_offer', 'wishlist_nudge', 'offer_campaign']);

/** The coupon as a dashed "your code" box. */
function couponBox(c: any) {
  if (!c?.code) return '';
  const saving = c.saving ? ` · saves you <b>${inr(c.saving)}</b> on these` : '';
  const min = Number(c.minOrder) > 0 ? `<div style="font-size:13px;color:${MUTED};margin-top:2px">On orders above ${inr(c.minOrder)}</div>` : '';
  return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin-top:18px;border:2px dashed ${BRAND};border-radius:14px;background:#F0F5EC">
    <tr><td style="padding:16px 18px">
      <div style="font-size:12px;color:${MUTED};letter-spacing:1px;text-transform:uppercase">Your code</div>
      <div style="font-size:26px;font-weight:bold;letter-spacing:2px;color:${BRAND};margin-top:2px">${esc(c.code)}</div>
      <div style="font-size:14px;margin-top:4px">${esc(c.title)}${saving}</div>${min}
    </td></tr></table>`;
}

/** Up to 4 products as a 2-column grid of cards. */
function productGrid(list: any[], heading: string) {
  const items = (list ?? []).slice(0, 4);
  if (!items.length) return '';
  const cell = (prod: any) => `<td width="50%" valign="top" style="padding:6px">
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="border:1px solid #E6ECE2;border-radius:14px">
      <tr><td style="padding:10px">${prod.images?.[0] ? `<img src="${esc(prod.images[0])}" width="100%" style="display:block;width:100%;border-radius:10px;aspect-ratio:1/1;object-fit:cover" alt="">` : ''}
        <div style="font-size:14px;line-height:1.35;margin-top:8px">${esc(prod.title)}</div>
        <div style="font-size:15px;font-weight:bold;margin-top:4px">${inr(prod.price)}${Number(prod.mrp) > Number(prod.price)
          ? ` <span style="color:${MUTED};font-weight:normal;text-decoration:line-through;font-size:13px">${inr(prod.mrp)}</span>` : ''}</div>
      </td></tr></table></td>`;
  const rows = [];
  for (let i = 0; i < items.length; i += 2) rows.push(`<tr>${cell(items[i])}${items[i + 1] ? cell(items[i + 1]) : '<td width="50%"></td>'}</tr>`);
  return `<p style="margin:22px 0 4px;font-size:15px;font-weight:bold">${heading}</p>
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin:0 -6px">${rows.join('')}</table>`;
}

function render(kind: string, p: any, unsubscribe?: string): { subject: string; html: string } | null {
  const name = esc(firstName(p.name));
  const prod = p.product;
  if (kind === 'welcome_offer' && p.coupon) {
    return {
      subject: `${firstName(p.name)}, a welcome gift for your first eco swap 🌱`,
      html: layout(`Welcome to Ecora, ${name}`, 'Here is a little something for your first order, plus picks we think you will like.',
        couponBox(p.coupon) + productGrid(p.products, 'Picked for you') +
          note('Use the code at checkout in the Ecora app. Every product is plastic-free and made from natural materials.'), unsubscribe),
    };
  }
  if (kind === 'wishlist_nudge' && p.products?.length) {
    return {
      subject: p.coupon ? `Your wishlist is waiting: save ${inr(p.coupon.saving)} with ${p.coupon.code}` : 'Your Ecora wishlist is waiting',
      html: layout(`Still thinking it over, ${name}?`, 'The things you saved are still in stock.',
        productGrid(p.products, 'From your wishlist') + couponBox(p.coupon) +
          note('Open your <b>Wishlist</b> in the Ecora app to add them to your bag. Orders above ₹499 ship free.'), unsubscribe),
    };
  }
  if (kind === 'offer_campaign') {
    const message = esc(p.message).replace(/\n/g, '<br>');
    return {
      subject: String(p.subject || 'An offer from Ecora'),
      html: layout(esc(p.subject), `Hi ${name}, ${message}`,
        couponBox(p.coupon) + productGrid(p.products, 'Picked for you') + note('Shop it in the Ecora app.'), unsubscribe),
    };
  }
  if (kind === 'price_drop' && prod) {
    return {
      subject: `Price drop on your wishlist: ${prod.title}`,
      html: layout(`Good news, ${name}`, 'Something you saved just got cheaper.',
        productCard(prod, p.oldPrice) + note('Open the Ecora app and find it in your <b>Wishlist</b>. Prices can change again, so don\'t wait too long.')),
    };
  }
  if (kind === 'back_in_stock' && prod) {
    return {
      subject: `Back in stock: ${prod.title}`,
      html: layout(`It's back, ${name}! 🌿`, 'A product on your wishlist is available again.',
        productCard(prod) + note('Open the Ecora app to grab it from your <b>Wishlist</b> before it sells out again.')),
    };
  }
  if (kind === 'restock' && prod) {
    return {
      subject: `Time to restock: ${prod.title}`,
      html: layout(`Running low, ${name}?`, 'You bought this a while ago, so it may be time for a fresh one.',
        productCard(prod) + note('Reorder in a tap from the <b>Time to restock</b> row on the Ecora home screen. You can turn these emails off in the app\'s notifications.')),
    };
  }
  if (kind === 'cart_reminder') {
    const items = (p.cart?.items ?? []).map((l: any) => ({ image: l.product.images?.[0], title: l.product.title, qty: l.qty, price: l.product.price }));
    if (!items.length) return null;
    return {
      subject: 'You left something in your Ecora cart 🌱',
      html: layout(
        `${name}, your cart is waiting`,
        'The eco-friendly picks you chose are still in your cart. Stock is limited, so complete your order before they sell out.',
        itemsTable(items) +
          `<p style="margin:14px 0 0;font-size:15px"><b>Cart total: ${inr(p.cart.subtotal)}</b></p>` +
          note('Open the Ecora app and tap <b>Cart</b> to check out. Orders above ₹499 ship free.'),
      ),
    };
  }

  const o = p.order;
  if (!o) return null;
  const id = shortId(o._id);
  const items = o.items.map((i: any) => ({ image: i.image, title: i.title, qty: i.qty, price: i.price }));
  const method = o.paymentMethod === 'cod' ? 'Cash on delivery' : 'Paid online';
  switch (kind) {
    case 'order_confirmed':
      return {
        subject: `Your Ecora order ${id} is confirmed`,
        html: layout(`Thank you, ${name}! 🌿`, `Your order <b>${id}</b> is confirmed. Payment: ${method}.`,
          itemsTable(items) + totals(o) + address(o.shippingAddress) +
            (o.gift ? note(`🎁 Sent as a gift: prices won't be in the parcel${o.giftNote ? `, and your note "<i>${esc(o.giftNote)}</i>" goes with it` : ''}.`) : '') +
            note('We\'ll email you again when it ships. You can track it any time in the Ecora app under <b>Orders</b>.')),
      };
    case 'order_shipped':
      return {
        subject: `Your Ecora order ${id} is on its way 🚚`,
        html: layout('Your order has shipped', `Good news, ${name}: order <b>${id}</b> is on its way to you.`,
          itemsTable(items) + address(o.shippingAddress) +
            (o.paymentMethod === 'cod' ? note(`Please keep <b>${inr(o.amounts.total)}</b> ready for cash on delivery.`) : '')),
      };
    case 'order_delivered':
      return {
        subject: `Delivered: your Ecora order ${id}`,
        html: layout('Delivered 🎉', `${name}, order <b>${id}</b> has been delivered. We hope you love it.`,
          itemsTable(items) + note('Liked it? Leave a review from the order page in the Ecora app. It helps other conscious shoppers.')),
      };
    case 'order_cancelled': {
      const status = o.payment?.status;
      return {
        subject: `Your Ecora order ${id} was cancelled`,
        html: layout('Order cancelled', `Order <b>${id}</b> has been cancelled.`,
          itemsTable(items) + totals(o) +
            note(status === 'refunded'
              ? `A refund of <b>${inr(o.amounts.total)}</b> has been issued to your original payment method. It usually reaches you in 5–7 working days.`
              : status === 'paid' && o.paymentMethod === 'online'
                ? `Your payment of <b>${inr(o.amounts.total)}</b> is being refunded to your original payment method. It usually reaches you in 5–7 working days.`
                : 'No payment was taken for this order.')),
      };
    }
  }
  return null;
}

Deno.serve(async (req) => {
  if (req.headers.get('x-cron-secret') !== Deno.env.get('CRON_SECRET')) return json({ message: 'Forbidden' }, 403);
  const user = Deno.env.get('GMAIL_USER');
  const pass = Deno.env.get('GMAIL_APP_PASSWORD');
  if (!user || !pass) return json({ message: 'Email is not configured' }, 503);

  const db = admin();
  const transport = nodemailer.createTransport({ host: 'smtp.gmail.com', port: 465, secure: true, auth: { user, pass } });
  const batch = await rpc<any[]>(db, 'claim_emails', { p_limit: 20 });
  let sent = 0;
  for (const mail of batch) {
    try {
      const unsubscribe = OFFER_KINDS.has(mail.kind) && mail.payload?.userId
        ? `${Deno.env.get('SUPABASE_URL')}/functions/v1/unsubscribe?u=${mail.payload.userId}&t=${await unsubscribeToken(mail.payload.userId)}`
        : undefined;
      banner = await artFor(mail.kind);
      const msg = render(mail.kind, mail.payload, unsubscribe);
      if (msg) {
        await transport.sendMail({
          from: `"Ecora" <${user}>`, to: mail.to, subject: msg.subject, html: msg.html,
          // Lets Gmail and others show their own "Unsubscribe" button for offer emails
          headers: unsubscribe ? { 'List-Unsubscribe': `<${unsubscribe}>`, 'List-Unsubscribe-Post': 'List-Unsubscribe=One-Click' } : undefined,
        });
        sent++;
      }
      await rpc(db, 'finish_email', { p_id: mail.id, p_ok: true });
    } catch (e) {
      console.error('send failed', mail.id, e);
      await rpc(db, 'finish_email', { p_id: mail.id, p_ok: false, p_error: String((e as Error).message ?? e) });
    }
  }
  return json({ claimed: batch.length, sent });
});
