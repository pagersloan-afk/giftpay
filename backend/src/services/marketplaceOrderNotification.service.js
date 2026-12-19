'use strict';

const admin = require('firebase-admin');
const { sendEmail } = require('./email.service');
const { sendNotification } = require('../../utils/notify');

const db = admin.firestore();
const esc = (value) => String(value ?? '').replace(/[&<>"']/g, (char) => ({
  '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
}[char]));
const money = (value) => `₦${(Number(value) || 0).toLocaleString('en-NG', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

function receiptHtml(checkout, sellerOrders) {
  const lines = (Array.isArray(checkout.items) ? checkout.items : []).map((item) => `
    <tr>
      <td style="padding:10px 8px;border-bottom:1px solid #e5e7eb">${esc(item.name)}<br><small style="color:#64748b">${esc(item.storeName || 'GiftPay seller')}</small></td>
      <td style="padding:10px 8px;border-bottom:1px solid #e5e7eb;text-align:center">${Number(item.quantity) || 0}</td>
      <td style="padding:10px 8px;border-bottom:1px solid #e5e7eb;text-align:right">${money(item.lineTotal)}</td>
    </tr>`).join('');
  const sellers = sellerOrders.map((order) => `<li>${esc(order.storeName || 'Seller')} — ${esc(order.status || 'pending')}</li>`).join('');
  return `<!doctype html><html><body style="margin:0;background:#f1f5f9;font-family:Arial,sans-serif;color:#0f172a;padding:24px">
  <div style="max-width:680px;margin:auto;background:#fff;border-radius:16px;overflow:hidden">
    <div style="background:#10213a;color:#fff;padding:24px"><h1 style="margin:0">GiftPay order receipt</h1><p style="margin:8px 0 0">Your order has been placed successfully.</p></div>
    <div style="padding:24px"><p><b>Checkout reference:</b> ${esc(checkout.id)}</p><p><b>Payment status:</b> Reserved</p><p><b>Order date:</b> ${esc(new Date().toLocaleString('en-NG'))}</p>
    <table style="width:100%;border-collapse:collapse"><thead><tr><th style="text-align:left;padding:8px">Item</th><th>Qty</th><th style="text-align:right">Amount</th></tr></thead><tbody>${lines}</tbody></table>
    <div style="text-align:right;padding:12px 8px 0;font-size:13px;color:#475569">Subtotal: ${money(checkout.subtotal)}</div><div style="text-align:right;padding:6px 8px;font-size:13px;color:#475569">Delivery: ${money(checkout.deliveryFee)}</div><div style="text-align:right;padding:12px 8px;font-size:18px"><b>Total reserved: ${money(checkout.total)}</b></div>
    <p><b>Delivery address:</b> ${esc(checkout.deliveryAddress)}</p><p><b>Contact:</b> ${esc(checkout.phone)}</p>
    <h3>Seller fulfilment</h3><ul>${sellers}</ul>
    <p style="color:#475569;line-height:1.6">Your payment is reserved, not yet released to sellers. Each seller's payment is settled after the relevant delivery is confirmed in GiftPay. Keep your delivery confirmation code private.</p>
    <p style="color:#64748b;font-size:12px">This is an automatic GiftPay receipt. You can view your order and status updates in the GiftPay app.</p></div>
  </div></body></html>`;
}

async function sendMarketplaceOrderNotifications({ checkout, sellerOrderIds = [] }) {
  if (!checkout?.id || !checkout?.customerUid) return;
  const orderSnaps = await Promise.all(sellerOrderIds.map((id) => db.collection('marketplaceSellerOrders').doc(String(id)).get()));
  const sellerOrders = orderSnaps.filter((snap) => snap.exists).map((snap) => ({ id: snap.id, ...snap.data() }));

  // In-app and push notifications are deliberately separated from receipt email.
  // The 'marketplace' category is not a transaction-email category in notify.js.
  try {
    await sendNotification(
      checkout.customerUid,
      'Order placed successfully',
      `Your GiftPay order ${checkout.id.slice(0, 12)} was placed. ${money(checkout.total)} is reserved pending fulfilment.`,
      'marketplace',
      { targetType: 'marketplace_customer_order', checkoutId: checkout.id },
    );
  } catch (error) {
    console.error('[Marketplace order notification] Customer notification failed:', error.message || error);
  }
  await Promise.all(sellerOrders.map(async (order) => {
    const sellerUid = String(order.sellerUid || order.merchantUid || '');
    if (!sellerUid) return;
    try {
      await sendNotification(
        sellerUid,
        'New marketplace order',
        `You have a new order from ${String(order.storeName || 'your storefront')}.`,
        'marketplace',
        {
          targetType: 'marketplace_seller_order',
          orderId: String(order.id),
          storefrontId: String(order.storefrontId || ''),
        },
      );
    } catch (error) {
      console.error('[Marketplace order notification] Seller notification failed:', error.message || error);
    }
  }));

  const userSnap = await db.collection('users').doc(checkout.customerUid).get();
  const user = userSnap.exists ? userSnap.data() || {} : {};
  const email = String(user.email || '').trim();
  if (email && user.emailAlerts === true && user.transactionUpdates !== false) {
    try {
      await sendEmail({
        to: email,
        subject: `GiftPay order receipt — ${checkout.id.slice(0, 12)}`,
        html: receiptHtml(checkout, sellerOrders),
        fromName: 'GiftPay',
      });
    } catch (error) {
      // The checkout is already committed. Email failures must never undo payment.
      console.error('[Marketplace receipt email] Failed:', error.message || error);
    }
  }
}

async function sendMarketplaceOrderStatusNotification({ userId, order = {}, status, checkoutStatus }) {
  if (!userId) return;
  const labels = {
    processing: 'is being prepared', ready_for_pickup: 'is ready for pickup',
    shipped: 'has been dispatched', delivered_pending_confirmation: 'is waiting for you to share the delivery code so the seller can verify handover',
    delivered: 'has been marked delivered', cancelled: 'was cancelled and its reserved amount refunded',
  };
  const store = String(order.storeName || 'A seller');
  const message = `${store}: your order ${labels[status] || `status changed to ${status}`}.`;
  const suffix = checkoutStatus ? ` Overall checkout status: ${checkoutStatus.replaceAll('_', ' ')}.` : '';
  await sendNotification(
    userId,
    'GiftPay order update',
    `${message}${suffix}`,
    'marketplace',
    { targetType: 'marketplace_customer_order', orderId: String(order.id || ''), checkoutId: String(order.checkoutId || '') },
  );
}

async function sendMarketplaceSellerCancellationNotification({ sellerUid, order = {} }) {
  if (!sellerUid) return;
  const store = String(order.storeName || 'Your storefront');
  const orderRef = String(order.id || '').slice(0, 12);
  await sendNotification(
    sellerUid,
    'Marketplace order cancelled',
    `${store}: the customer cancelled order ${orderRef}. The customer refund has been processed and tracked stock has been restored where available.`,
    'marketplace',
    { targetType: 'marketplace_seller_order', orderId: String(order.id || ''), storefrontId: String(order.storefrontId || '') },
  );
}

module.exports = { sendMarketplaceOrderNotifications, sendMarketplaceOrderStatusNotification, sendMarketplaceSellerCancellationNotification };
