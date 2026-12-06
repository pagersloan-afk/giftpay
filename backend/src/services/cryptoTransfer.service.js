'use strict';
/** GiftPay crypto receive/send orchestration.
 * Receive addresses are fetched from Busha's business-profile endpoint. Busha's
 * published endpoint is profile-scoped (not customer-scoped), so addresses are
 * returned as PREVIEW ONLY and never credited to an internal wallet here.
 * Withdrawals use GiftPay ledger reserve/release/consume and provider status
 * reconciliation. Ambiguous provider submissions remain reserved for review.
 */
const admin = require('firebase-admin');
const Busha = require('./busha.service');
const Ledger = require('./cryptoLedger.service');
const db = admin.firestore();
// Production requires explicit, separate feature flags. In sandbox only, the
// existing BUSHA_TRADING_ENABLED=true switch may be used as a convenience to
// exercise quote/receive-address API calls while the dedicated flags are being
// configured. This never enables deposit crediting.
const isTrue = (value) => String(value || '').trim().toLowerCase() === 'true';
const isSandbox = () => String(process.env.BUSHA_ENV || 'sandbox').trim().toLowerCase() !== 'production';
const sandboxTestSwitch = () => isSandbox() && isTrue(process.env.BUSHA_TRADING_ENABLED);
const enabled = () => isTrue(process.env.BUSHA_WITHDRAWALS_ENABLED) || sandboxTestSwitch();
const addressPreviewEnabled = () => isTrue(process.env.BUSHA_RECEIVE_ADDRESS_PREVIEW_ENABLED) || sandboxTestSwitch();
const colQuotes = () => db.collection('busha_giftpay_send_quotes');
const colOps = () => db.collection('busha_giftpay_crypto_sends');
const now = () => admin.firestore.FieldValue.serverTimestamp();
const code = v => String(v || '').trim().toUpperCase();
function fail(message, statusCode = 400) { throw Object.assign(new Error(message), { statusCode }); }
function requestId(raw) { const s = String(raw || '').trim(); if (!/^[A-Za-z0-9_-]{8,64}$/.test(s)) fail('REQUEST_ID_INVALID', 400); return s; }
function validAddress(raw) { const s = String(raw || '').trim(); if (s.length < 10 || s.length > 180) fail('ADDRESS_INVALID', 400); return s; }
function amount(raw, asset) { const s = String(raw ?? '').trim(); try { Ledger.toBaseUnits(s, Ledger.precisionFor(asset)); } catch (e) { fail(e.message === 'AMOUNT_PRECISION_EXCEEDED' ? e.message : 'AMOUNT_INVALID', 400); } if (BigInt(Ledger.toBaseUnits(s, Ledger.precisionFor(asset))) <= 0n) fail('AMOUNT_INVALID', 400); return s; }
function unwrap(data) { let v=data; for(let i=0;i<4;i++){ if(v&&typeof v==='object'&&!Array.isArray(v)&&v.data&&typeof v.data==='object')v=v.data; else if(v&&typeof v==='object'&&(v.quote||v.transfer))v=v.quote||v.transfer; else break;} return v; }
function transferStatusClass(raw) { const s=String(raw||'').toLowerCase(); if(s==='funds_delivered')return 'SUCCESS'; if(['funds_not_delivered','funds_refunded','cancelled','reverse_fund_conversion'].includes(s))return 'FAILED'; return 'PENDING'; }
async function linked(uid) { const s=await db.collection('busha_customer_links').doc(uid).get(); const d=s.data()||{}; if(!s.exists||!d.bushaCustomerId)fail('BUSHA_CUSTOMER_REQUIRED',409); return d; }
function addressFrom(data) {
  const seen = new Set();
  function scan(value, depth = 0) {
    if (depth > 8 || value == null) return null;
    if (typeof value === 'string') return value.trim() ? { address: value.trim(), node: {} } : null;
    if (typeof value !== 'object' || seen.has(value)) return null;
    seen.add(value);
    if (Array.isArray(value)) {
      for (const item of value) { const hit = scan(item, depth + 1); if (hit) return hit; }
      return null;
    }
    for (const key of ['address','deposit_address','wallet_address','crypto_address','depositAddress','walletAddress']) {
      const v = value[key];
      if (typeof v === 'string' && v.trim()) return { address: v.trim(), node: value };
    }
    for (const key of ['data','result','wallet','deposit','addresses','items','address_details']) {
      if (value[key] && typeof value[key] === 'object') {
        const hit = scan(value[key], depth + 1);
        if (hit) return hit;
      }
    }
    return null;
  }
  const hit = scan(data);
  if (!hit) fail('DEPOSIT_ADDRESS_UNAVAILABLE', 502);
  const node = hit.node || {};
  return {
    address: hit.address,
    network: node.network || node.chain || node.network_name || node.blockchain || null,
    memo: node.memo || node.tag || node.destination_tag || node.payment_id || null
  };
}
async function receiveAddress(uid, asset) {
  if (!addressPreviewEnabled()) fail('RECEIVE_ADDRESS_PREVIEW_DISABLED', 503);
  const customer = await linked(uid);
  const customerProfileId = String(customer.bushaCustomerId || '').trim();
  if (!customerProfileId) fail('BUSHA_CUSTOMER_REQUIRED', 409);
  const a = code(asset);
  if (!/^[A-Z0-9]{2,12}$/.test(a)) fail('ASSET_INVALID', 400);

  // IMPORTANT: request the address in the authenticated GiftPay user's Busha
  // customer context. Never fall back to the omnibus business profile here.
  const response = await Busha.getDepositAddress(a, customerProfileId);
  const parsed = addressFrom(response);
  return {
    asset: a,
    ...parsed,
    bushaCustomerId: customerProfileId,
    environment: isSandbox() ? 'sandbox' : 'production',
    depositCreditEnabled: false,
    attributionSupported: false,
    warning: 'Customer-profile address lookup test only. GiftPay has not yet verified deposit webhooks, customer attribution, confirmation policy or automatic wallet crediting. Do not send real funds until those controls are enabled.'
  };
}
async function withdrawalNetworks(uid, asset) {
  if (!enabled()) fail('BUSHA_WITHDRAWALS_DISABLED', 503);
  const customer = await linked(uid);
  const customerProfileId = String(customer.bushaCustomerId || '').trim();
  if (!customerProfileId) fail('BUSHA_CUSTOMER_REQUIRED', 409);
  const a = code(asset);
  if (!/^[A-Z0-9]{2,12}$/.test(a)) fail('ASSET_INVALID', 400);
  const rawCurrency = unwrap(await Busha.getCurrency(a)); const c=rawCurrency?.currency||rawCurrency?.data?.currency||rawCurrency; const networks=Array.isArray(c?.supported_networks)?c.supported_networks:[]; return {asset:a,networks:networks.filter(n=>n&&n.withdrawal===true&&String(n.status||'').toLowerCase()==='active').map(n=>({id:n.id||null,network:n.network||n.id||null,name:n.name||n.id||n.network||'Network',min:n.min_withdrawal_amount||null,max:n.max_withdrawal_amount||null,fee:n.withdrawal_fee||null}))}; }
function validateWithdrawalNetwork(asset, network, options) { const match=options.find(n=>code(n.network)===code(network)||code(n.id)===code(network)); if(!match)fail('NETWORK_WITHDRAWAL_UNSUPPORTED',400); return match; }
async function createSendQuote(uid, input) {
 if (!enabled()) fail('BUSHA_WITHDRAWALS_DISABLED', 503);
 const customer = await linked(uid);
 const customerProfileId = String(customer.bushaCustomerId || '').trim();
 if (!customerProfileId) fail('BUSHA_CUSTOMER_REQUIRED', 409);
 const asset=code(input.asset); if(!/^[A-Z0-9]{2,12}$/.test(asset))fail('ASSET_INVALID',400); const amt=amount(input.amount,asset); const net=code(input.network); if(!/^[A-Z0-9_-]{2,24}$/.test(net))fail('NETWORK_INVALID',400); const options=(await withdrawalNetworks(uid,asset)).networks; const selectedNetwork=validateWithdrawalNetwork(asset,net,options); const precision=Ledger.precisionFor(asset); const amountUnits=BigInt(Ledger.toBaseUnits(amt,precision)); if(selectedNetwork.min&&amountUnits<BigInt(Ledger.toBaseUnits(selectedNetwork.min,precision)))fail('WITHDRAWAL_BELOW_MINIMUM',400); if(selectedNetwork.max&&amountUnits>BigInt(Ledger.toBaseUnits(selectedNetwork.max,precision)))fail('WITHDRAWAL_ABOVE_MAXIMUM',400); const addr=validAddress(input.address); const memo=String(input.memo||'').trim().slice(0,120); const id=requestId(input.requestId); const ref=`GP_SEND_${id}`; const docRef=colQuotes().doc(`${uid}_${id}`); const prior=await docRef.get(); if(prior.exists){const d=prior.data(); if(d.asset!==asset||d.amount!==amt||d.network!==net||d.address!==addr||d.memo!==memo)fail('IDEMPOTENCY_CONFLICT',409); return d; }
 const body={source_currency:asset,target_currency:asset,source_amount:amt,reference:ref,pay_in:{type:'balance'},pay_out:{type:'address',address:addr,network:net,...(memo?{memo}:{})}};
 const provider=unwrap(await Busha.createQuote(body, customerProfileId)); const quoteId=provider?.id||provider?.quote?.id; if(!quoteId)fail('BUSHA_SEND_QUOTE_ID_MISSING',502);
 const d={userId:uid,requestId:id,asset,amount:amt,network:net,networkInfo:selectedNetwork,address:addr,memo,quoteId,quoteReference:ref,quoteData:provider,expiresAt:provider?.expires_at||null,status:'QUOTED',createdAt:now(),updatedAt:now()}; await docRef.create(d); return d; }
async function submitSend(uid,input) {
 if (!enabled()) fail('BUSHA_WITHDRAWALS_DISABLED', 503);
 const customer = await linked(uid);
 const customerProfileId = String(customer.bushaCustomerId || '').trim();
 if (!customerProfileId) fail('BUSHA_CUSTOMER_REQUIRED', 409);
 const id=requestId(input.requestId); const qRef=colQuotes().doc(`${uid}_${id}`); const qSnap=await qRef.get(); if(!qSnap.exists)fail('SEND_QUOTE_NOT_FOUND',404); const q=qSnap.data(); if(String(input.quoteId||'')!==String(q.quoteId))fail('SEND_QUOTE_MISMATCH',409); if(q.expiresAt&&Date.parse(q.expiresAt)<=Date.now())fail('SEND_QUOTE_EXPIRED',409); const opRef=colOps().doc(`${uid}_${id}`); const existing=await opRef.get(); if(existing.exists)return existing.data();
 // Persist intent first. A repeated request will return this operation and will
 // never blindly resubmit a provider transfer.
 const intent={userId:uid,requestId:id,asset:q.asset,amount:q.amount,network:q.network,address:q.address,memo:q.memo||null,quoteId:q.quoteId,quoteReference:q.quoteReference,status:'RESERVING',providerTransferId:null,createdAt:now(),updatedAt:now()}; await opRef.create(intent);
 let reserveCompleted=false;
 try { await Ledger.reserve(uid,q.asset,q.amount,`${id}_reserve`,{cryptoSendRequestId:id,provider:'busha',network:q.network,quoteId:q.quoteId}); reserveCompleted=true; await opRef.set({status:'SUBMITTING',reserved:true,updatedAt:now()},{merge:true}); }
 catch(e){ if(reserveCompleted) await Ledger.release(uid,q.asset,q.amount,`${id}_release`,{cryptoSendRequestId:id,reason:'Provider submission has not started'}).catch(()=>{}); await opRef.set({status:'FAILED',reserved:false,failureCode:e.message||'RESERVE_FAILED',updatedAt:now()},{merge:true}); throw e; }
 try { const response=await Busha.createTransfer({quote_id:q.quoteId}, customerProfileId); const p=unwrap(response); const transferId=p?.id||p?.transfer?.id; if(!transferId){await opRef.set({status:'NEEDS_REVIEW',providerResponse:p||null,submissionUnconfirmed:true,updatedAt:now()},{merge:true}); return (await opRef.get()).data();} await opRef.set({providerTransferId:transferId,providerStatus:p.status||null,providerData:p,status:'PENDING',updatedAt:now()},{merge:true}); return await reconcile(uid,id,p); }
 catch(e){const ps=Number(e.providerStatus||0); if(ps>=400&&ps<500&&ps!==408){await Ledger.release(uid,q.asset,q.amount,`${id}_release`,{cryptoSendRequestId:id,providerStatus:ps}); await opRef.set({status:'FAILED',providerStatus:ps,failureCode:e.message||'BUSHA_REJECTED',reserved:false,updatedAt:now()},{merge:true}); return (await opRef.get()).data();} await opRef.set({status:'NEEDS_REVIEW',submissionUnconfirmed:true,errorCode:e.message||'PROVIDER_UNCONFIRMED',updatedAt:now()},{merge:true}); return (await opRef.get()).data(); }
}
async function getSend(uid,idRaw){const id=requestId(idRaw);const s=await colOps().doc(`${uid}_${id}`).get();if(!s.exists)fail('SEND_NOT_FOUND',404);return s.data();}
async function reconcile(uid,idRaw,provided){const customer = await linked(uid); const customerProfileId = String(customer.bushaCustomerId || '').trim(); const id=requestId(idRaw);const ref=colOps().doc(`${uid}_${id}`);const s=await ref.get();if(!s.exists)fail('SEND_NOT_FOUND',404);const d=s.data();if(['SUCCESS','FAILED'].includes(d.status))return d;if(!d.providerTransferId){return d;}const p=provided||unwrap(await Busha.getTransfer(d.providerTransferId, customerProfileId));if(!p)fail('PROVIDER_STATUS_UNAVAILABLE',502);const outcome=transferStatusClass(p.status);let patch={providerStatus:p.status||null,providerData:p,updatedAt:now()};if(outcome==='SUCCESS'){await Ledger.consumeReserved(uid,d.asset,d.amount,`${id}_consume`,{cryptoSendRequestId:id,providerTransferId:d.providerTransferId,providerStatus:p.status});patch.status='SUCCESS';patch.reserved=false;patch.completedAt=now();}else if(outcome==='FAILED'){await Ledger.release(uid,d.asset,d.amount,`${id}_release`,{cryptoSendRequestId:id,providerTransferId:d.providerTransferId,providerStatus:p.status});patch.status='FAILED';patch.reserved=false;patch.failureCode=p.status||'PROVIDER_TRANSFER_FAILED';patch.failedAt=now();}else patch.status=d.status==='NEEDS_REVIEW'?'NEEDS_REVIEW':'PENDING';await ref.set(patch,{merge:true});return {...d,...patch};}
async function requery(uid,id){return reconcile(uid,id);}
module.exports={enabled,addressPreviewEnabled,receiveAddress,withdrawalNetworks,createSendQuote,submitSend,getSend,requery};
