'use strict';
/** GiftPay Phase 2 Busha quote/trade orchestration.
 * Trading remains disabled until BUSHA_TRADING_ENABLED=true is explicitly set.
 * Uses the existing Busha service and Phase 1 internal crypto ledger.
 */
const admin = require('firebase-admin');
const Busha = require('./busha.service');
const CryptoLedger = require('./cryptoLedger.service');
const db = admin.firestore();
const enabled = () => String(process.env.BUSHA_TRADING_ENABLED || '').toLowerCase() === 'true';
const quoteCol = () => db.collection('busha_giftpay_quotes');
const tradeCol = () => db.collection('busha_giftpay_trades');
const userTx = (uid, ref) => db.collection('users').doc(uid).collection('transactions').doc(ref);
const serverTime = () => admin.firestore.FieldValue.serverTimestamp();
const code = (s) => String(s || '').trim().toUpperCase();
function idempotencyId(raw) { const s = String(raw || '').trim(); if (!/^[A-Za-z0-9_-]{8,80}$/.test(s)) throw Object.assign(new Error('REQUEST_ID_INVALID'), { statusCode: 400 }); return s; }
function amountString(raw, precision=8) { const s=String(raw ?? '').trim(); if (!/^(?:0|[1-9]\d*)(?:\.\d+)?$/.test(s) || Number(s)<=0) throw Object.assign(new Error('AMOUNT_INVALID'),{statusCode:400}); if ((s.split('.')[1]||'').length>precision) throw Object.assign(new Error('AMOUNT_PRECISION_INVALID'),{statusCode:400}); return s; }
function ngnKobo(raw) { const s=String(raw ?? '').trim(); if (!/^(?:0|[1-9]\d*)(?:\.\d{1,2})?$/.test(s) || Number(s)<=0) throw Object.assign(new Error('AMOUNT_INVALID'),{statusCode:400}); return Math.round(Number(s)*100); }
function ngnFromKobo(k) { return Number((Number(k)/100).toFixed(2)); }
function statusClass(raw) { const s=String(raw||'').toLowerCase(); if (['funds_delivered'].includes(s)) return 'SUCCESS'; if (['funds_not_delivered','funds_refunded','cancelled','reverse_fund_conversion'].includes(s)) return 'FAILED'; return 'PENDING'; }
function errorCode(err) { return err?.message || 'CRYPTO_TRADE_ERROR'; }
function unwrap(data) { let value=data; for(let i=0;i<3;i++){ if(value && typeof value==='object' && !Array.isArray(value) && value.data && typeof value.data==='object') value=value.data; else if(value && typeof value==='object' && (value.quote||value.transfer)) value=value.quote||value.transfer; else break; } return value; }
async function getLinkedCustomer(uid) { const snap=await db.collection('busha_customer_links').doc(uid).get(); const d=snap.data()||{}; if (!snap.exists || !d.bushaCustomerId) throw Object.assign(new Error('BUSHA_CUSTOMER_REQUIRED'),{statusCode:409}); return d; }
async function createQuote(uid, direction, input) {
 if (!enabled()) throw Object.assign(new Error('BUSHA_TRADING_DISABLED'),{statusCode:503});
 await getLinkedCustomer(uid);
 const asset=code(input.asset); if (!/^[A-Z0-9]{2,12}$/.test(asset) || asset==='NGN') throw Object.assign(new Error('ASSET_INVALID'),{statusCode:400});
 const source=direction==='BUY'?'NGN':asset, target=direction==='BUY'?asset:'NGN';
 const amount=direction==='BUY'?String(ngnFromKobo(ngnKobo(input.amount))):amountString(input.amount,CryptoLedger.precisionFor(asset));
 const requestId=idempotencyId(input.requestId); const quoteRef=`GPQ_${requestId}`;
 const qRef=quoteCol().doc(`${uid}_${requestId}`); const existing=await qRef.get(); if(existing.exists) { const prior=existing.data(); if(prior.direction!==direction||prior.asset!==asset||prior.inputAmount!==amount) throw Object.assign(new Error('IDEMPOTENCY_CONFLICT'),{statusCode:409}); return prior; }
 const body={source_currency:source,target_currency:target,source_amount:amount,reference:quoteRef,pay_in:{type:'balance'},pay_out:{type:'balance'}};
 const response=await Busha.createQuote(body); const quote=unwrap(response); const quoteId=quote?.id || quote?.quote?.id;
 if(!quoteId) throw Object.assign(new Error('BUSHA_QUOTE_ID_MISSING'),{statusCode:502});
 const quoteTargetAmount=quote?.target_amount ?? quote?.amounts?.target_amount ?? null; const quoteSourceAmount=quote?.source_amount ?? quote?.amounts?.source_amount ?? amount; const doc={userId:uid,direction,asset,inputAmount:amount,sourceCurrency:source,targetCurrency:target,quoteId,quoteReference:quoteRef,quoteData:quote,expectedTargetAmount:quoteTargetAmount,expectedSourceAmount:quoteSourceAmount,status:quote.status||'pending',expiresAt:quote.expires_at||null,createdAt:serverTime(),updatedAt:serverTime()};
 await qRef.create(doc); return {id:quoteId,direction,asset,inputAmount:amount,sourceCurrency:source,targetCurrency:target,quoteData:quote,expiresAt:quote.expires_at||null,quoteReference:quoteRef};
}
async function walletReserveNGN(uid, reference, amountKobo, title, metadata={}) {
 const walletRef=db.collection('wallets').doc(uid), debitRef=db.collection('wallet_ledger').doc(`${reference}_debit`);
 await db.runTransaction(async tx=>{ const [w,l]=await Promise.all([tx.get(walletRef),tx.get(debitRef)]); if(l.exists) return; if(!w.exists) throw Object.assign(new Error('WALLET_NOT_FOUND'),{statusCode:404}); const balanceK=Math.round(Number(w.data().balance||0)*100); if(balanceK<amountKobo) throw Object.assign(new Error('INSUFFICIENT_NGN_BALANCE'),{statusCode:400}); const transactions=Array.isArray(w.data().transactions)?w.data().transactions:[]; const walletTxn={id:reference,type:'debit',title,amount:ngnFromKobo(amountKobo),timestamp:Date.now(),status:'pending',provider:'busha',reference,metadata}; tx.update(walletRef,{balance:ngnFromKobo(balanceK-amountKobo),transactions:admin.firestore.FieldValue.arrayUnion(walletTxn),updatedAt:serverTime()}); tx.create(debitRef,{userId:uid,reference,type:'crypto_buy_debit',amount:ngnFromKobo(amountKobo),amountKobo,status:'reserved',createdAt:serverTime(),metadata}); });
}
async function walletRefundNGN(uid, reference, amountKobo, reason) {
 const walletRef=db.collection('wallets').doc(uid), refundRef=db.collection('wallet_ledger').doc(`${reference}_refund`), tradeRef=tradeCol().doc(reference);
 await db.runTransaction(async tx=>{ const [w,r,t]=await Promise.all([tx.get(walletRef),tx.get(refundRef),tx.get(tradeRef)]); if(r.exists||!w.exists||!t.exists) return; const d=t.data(); if(d.walletRefunded||d.status==='SUCCESS') return; const bal=Math.round(Number(w.data().balance||0)*100); const txns=Array.isArray(w.data().transactions)?[...w.data().transactions]:[]; const ix=txns.findIndex(x=>x?.id===reference); if(ix>=0) txns[ix]={...txns[ix],status:'refunded',failureReason:reason}; txns.push({id:`${reference}_refund`,type:'credit',title:'Refund: crypto buy',amount:ngnFromKobo(amountKobo),timestamp:Date.now(),status:'success',provider:'busha',reference,reason}); tx.update(walletRef,{balance:ngnFromKobo(bal+amountKobo),transactions:txns,updatedAt:serverTime()}); tx.create(refundRef,{userId:uid,reference,type:'crypto_buy_refund',amount:ngnFromKobo(amountKobo),amountKobo,status:'completed',reason,createdAt:serverTime()}); tx.set(tradeRef,{walletRefunded:true,status:'FAILED',failureReason:reason,updatedAt:serverTime()},{merge:true}); tx.set(userTx(uid,reference),{status:'FAILED',walletRefunded:true,failureReason:reason,updatedAt:serverTime()},{merge:true}); });
}
async function submitTrade(uid,direction,input) {
 if(!enabled()) throw Object.assign(new Error('BUSHA_TRADING_DISABLED'),{statusCode:503});
 const requestId=idempotencyId(input.requestId), quoteId=String(input.quoteId||'').trim(); if(!quoteId) throw Object.assign(new Error('QUOTE_REQUIRED'),{statusCode:400});
 const qRef=quoteCol().doc(`${uid}_${requestId}`); const qSnap=await qRef.get(); if(!qSnap.exists) throw Object.assign(new Error('QUOTE_NOT_FOUND'),{statusCode:404}); const q=qSnap.data();
 if(q.direction!==direction||q.quoteId!==quoteId) throw Object.assign(new Error('QUOTE_MISMATCH'),{statusCode:409});
 if(q.expiresAt && Date.parse(q.expiresAt)<=Date.now()) throw Object.assign(new Error('QUOTE_EXPIRED'),{statusCode:409});
 const tradeRef=tradeCol().doc(requestId), existing=await tradeRef.get(); if(existing.exists) return existing.data();
 const uidRef=tradeRef; const amountKobo=direction==='BUY'?ngnKobo(q.inputAmount):null; const cryptoAmount=direction==='SELL'?q.inputAmount:null;
 // Reserve/debit customer value and write a durable intent before external submit.
 if(direction==='BUY') await walletReserveNGN(uid,requestId,amountKobo,`Buy ${q.asset}`,{quoteId}); else await CryptoLedger.reserve(uid,q.asset,cryptoAmount,`${requestId}_reserve`,{tradeReference:requestId,quoteId});
 const intent={reference:requestId,userId:uid,direction,asset:q.asset,quoteId,quoteReference:q.quoteReference,inputAmount:q.inputAmount,inputCurrency:q.sourceCurrency,outputCurrency:q.targetCurrency,inputAmountKobo:amountKobo,expectedCryptoAmount:direction==='BUY'?q.expectedTargetAmount:null,expectedNgnAmount:direction==='SELL'?q.expectedTargetAmount:null,status:'SUBMITTING',createdAt:serverTime(),updatedAt:serverTime()};
 await uidRef.create(intent); await userTx(uid,requestId).set({...intent,type:direction==='BUY'?'crypto_buy':'crypto_sell',title:direction==='BUY'?`Buy ${q.asset}`:`Sell ${q.asset}`,provider:'busha',timestamp:Date.now()});
 try {
   const response=await Busha.createTransfer({quote_id:quoteId}); const transfer=unwrap(response); const transferId=transfer?.id||transfer?.transfer?.id;
   if(!transferId) throw Object.assign(new Error('BUSHA_TRANSFER_ID_MISSING'),{ambiguous:true});
   const cls=statusClass(transfer.status); await tradeRef.set({providerTransferId:transferId,providerData:transfer,providerStatus:transfer.status||null,status:cls==='SUCCESS'?'PENDING':cls==='FAILED'?'PENDING':'PENDING',updatedAt:serverTime()},{merge:true});
   await userTx(uid,requestId).set({providerTransferId:transferId,providerStatus:transfer.status||null,providerData:transfer,status:'PENDING',updatedAt:serverTime()},{merge:true});
   return await reconcile(uid,requestId,transfer);
 } catch(e) {
   // Provider 4xx responses are explicit rejections; network and 5xx are ambiguous.
   const ps=Number(e.providerStatus||0); if(ps>=400 && ps<500 && ![408].includes(ps)) {
     if(direction==='BUY') await walletRefundNGN(uid,requestId,amountKobo,e.message||'Busha rejected the trade'); else await CryptoLedger.release(uid,q.asset,q.inputAmount,`${requestId}_sell_release`,{tradeReference:requestId,providerStatus:ps});
     await tradeRef.set({status:'FAILED',providerStatus:ps,failureReason:String(e.message||'Busha rejected the trade'),failedAt:serverTime(),updatedAt:serverTime()},{merge:true}); await userTx(uid,requestId).set({status:'FAILED',providerStatus:ps,failureReason:String(e.message||'Busha rejected the trade'),updatedAt:serverTime()},{merge:true}); return {...intent,status:'FAILED',failureReason:String(e.message||'Busha rejected the trade')};
   }
   // Timeout, 408, and 5xx after dispatch are ambiguous; do not release/refund.
   await tradeRef.set({status:'PENDING_RECONCILIATION',submissionError:String(e.message||'Provider submission unclear'),updatedAt:serverTime()},{merge:true});
   await userTx(uid,requestId).set({status:'PENDING_RECONCILIATION',updatedAt:serverTime()},{merge:true});
   return {...intent,status:'PENDING_RECONCILIATION',message:'Submission is unconfirmed. Funds remain reserved; requery this trade before retrying.'};
 }
}
async function reconcile(uid,reference,providerTransfer) {
 const tradeRef=tradeCol().doc(reference), snap=await tradeRef.get(); if(!snap.exists||snap.data().userId!==uid) throw Object.assign(new Error('TRADE_NOT_FOUND'),{statusCode:404}); const t=snap.data();
 const p=providerTransfer|| (t.providerTransferId?unwrap(await Busha.getTransfer(t.providerTransferId)):null); if(!p) throw Object.assign(new Error('PROVIDER_STATUS_UNAVAILABLE'),{statusCode:502});
 const outcome=statusClass(p.status); const patch={providerStatus:p.status||null,providerData:p,updatedAt:serverTime()};
 if(outcome==='SUCCESS' && t.status!=='SUCCESS') {
   if(t.direction==='BUY') await CryptoLedger.credit(uid,t.asset,p.target_amount||p.targetAmount||t.expectedCryptoAmount,`${reference}_buy_credit`,{tradeReference:reference,providerTransferId:t.providerTransferId,providerStatus:p.status});
   else { await CryptoLedger.consumeReserved(uid,t.asset,t.inputAmount,`${reference}_sell_consume`,{tradeReference:reference,providerTransferId:t.providerTransferId}); const ngnAmountKobo=ngnKobo(p.target_amount||p.targetAmount||t.expectedNgnAmount||'0'); await walletCreditNGN(uid,reference,ngnAmountKobo,{providerTransferId:t.providerTransferId}); patch.ngnCredit=ngnFromKobo(ngnAmountKobo); }
   patch.status='SUCCESS'; patch.completedAt=serverTime();
 } else if(outcome==='FAILED' && !['FAILED','SUCCESS'].includes(t.status)) {
   if(t.direction==='BUY') await walletRefundNGN(uid,reference,Number(t.inputAmountKobo||ngnKobo(t.inputAmount)),p.status||'Busha transfer failed'); else await CryptoLedger.release(uid,t.asset,t.inputAmount,`${reference}_sell_release`,{tradeReference:reference,providerStatus:p.status});
   patch.status='FAILED'; patch.failureReason=p.status||'Busha transfer failed'; patch.failedAt=serverTime();
 } else patch.status=t.status==='SUCCESS'||t.status==='FAILED'?t.status:'PENDING';
 await tradeRef.set(patch,{merge:true}); await userTx(uid,reference).set(patch,{merge:true}); return {...t,...patch,providerTransfer:p};
}
async function walletCreditNGN(uid,reference,amountKobo,metadata={}) { const walletRef=db.collection('wallets').doc(uid),ledgerRef=db.collection('wallet_ledger').doc(`${reference}_credit`); await db.runTransaction(async tx=>{const [w,l]=await Promise.all([tx.get(walletRef),tx.get(ledgerRef)]);if(l.exists)return;if(!w.exists)throw new Error('WALLET_NOT_FOUND');const b=Math.round(Number(w.data().balance||0)*100);const txns=Array.isArray(w.data().transactions)?w.data().transactions:[]; const walletTxn={id:`${reference}_sell_credit`,type:'credit',title:'Crypto sale proceeds',amount:ngnFromKobo(amountKobo),timestamp:Date.now(),status:'success',provider:'busha',reference,metadata};tx.update(walletRef,{balance:ngnFromKobo(b+amountKobo),transactions:admin.firestore.FieldValue.arrayUnion(walletTxn),updatedAt:serverTime()});tx.create(ledgerRef,{userId:uid,reference,type:'crypto_sell_credit',amount:ngnFromKobo(amountKobo),amountKobo,status:'completed',metadata,createdAt:serverTime()});}); }
async function getTrade(uid,reference){const snap=await tradeCol().doc(reference).get();if(!snap.exists||snap.data().userId!==uid)throw Object.assign(new Error('TRADE_NOT_FOUND'),{statusCode:404});return snap.data();}
async function requery(uid,reference){const t=await getTrade(uid,reference);if(t.status==='SUCCESS'||t.status==='FAILED')return t;if(!t.providerTransferId) return t;return reconcile(uid,reference);}
async function history(uid,limit=30){const n=Math.min(100,Math.max(1,Number(limit)||30));const snap=await tradeCol().where('userId','==',uid).orderBy('createdAt','desc').limit(n).get();return snap.docs.map(d=>({id:d.id,...d.data()}));}
module.exports={enabled,createQuote,submitTrade,getTrade,requery,history};
