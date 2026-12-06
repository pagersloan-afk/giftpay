'use strict';
const Transfer=require('../services/cryptoTransfer.service');
const {verifyTransactionPin}=require('../services/transactionPin.service');
function statusFor(code){return ({AUTH_REQUIRED:401,BUSHA_CUSTOMER_REQUIRED:409,RECEIVE_ADDRESS_PREVIEW_DISABLED:503,BUSHA_PROFILE_ID_REQUIRED:503,NETWORK_WITHDRAWAL_UNSUPPORTED:400,WITHDRAWAL_BELOW_MINIMUM:400,WITHDRAWAL_ABOVE_MAXIMUM:400,DEPOSIT_ADDRESS_UNAVAILABLE:502,BUSHA_WITHDRAWALS_DISABLED:503,ASSET_INVALID:400,AMOUNT_INVALID:400,AMOUNT_PRECISION_EXCEEDED:400,NETWORK_INVALID:400,ADDRESS_INVALID:400,REQUEST_ID_INVALID:400,IDEMPOTENCY_CONFLICT:409,SEND_QUOTE_NOT_FOUND:404,SEND_QUOTE_MISMATCH:409,SEND_QUOTE_EXPIRED:409,SEND_NOT_FOUND:404,INSUFFICIENT_CRYPTO_BALANCE:400,CRYPTO_WALLET_NOT_FOUND:404,RESERVE_AMOUNT_MISMATCH:409,INVALID_AMOUNT:400,BUSHA_SEND_QUOTE_ID_MISSING:502,PROVIDER_STATUS_UNAVAILABLE:502})[code]||500;}
function error(res, e) {
  const code = e?.message || 'CRYPTO_TRANSFER_ERROR';
  const status = e?.statusCode || statusFor(code);
  const diagnosticId = `crypto_${Date.now()}_${Math.random().toString(36).slice(2, 8)}`;

  // Do not log provider request headers, API tokens, profile IDs, full deposit
  // addresses, or customer PII. Busha's sanitized provider response is logged
  // in busha.service.js when BUSHA_CRYPTO_DEBUG=true.
  console.error('[GIFTPAY CRYPTO ERROR]', JSON.stringify({
    diagnosticId,
    code,
    httpStatus: status,
    providerStatus: e?.providerStatus ?? null,
    providerError: e?.providerError ?? null,
    providerMessage: e?.providerMessage ?? null,
    providerResponseReceived: e?.providerResponseReceived ?? null,
    providerResponseKeys: e?.providerResponseKeys ?? null,
    stack: process.env.NODE_ENV === 'production' ? undefined : e?.stack,
  }));

  return res.status(status).json({
    status: false,
    code,
    diagnosticId,
    message: status >= 500
      ? 'Crypto provider request failed. Contact support with the diagnostic ID.'
      : code.replaceAll('_', ' ').toLowerCase(),
  });
}
const uid=req=>req.user?.uid;
exports.receiveAddress=async(req,res)=>{try{if(!uid(req))return res.status(401).json({status:false,code:'AUTH_REQUIRED'});const data=await Transfer.receiveAddress(uid(req),req.params.asset);return res.json({status:true,data});}catch(e){return error(res,e);}};
exports.networks=async(req,res)=>{try{if(!uid(req))return res.status(401).json({status:false,code:'AUTH_REQUIRED'});const data=await Transfer.withdrawalNetworks(uid(req),req.params.asset);return res.json({status:true,data});}catch(e){return error(res,e);}};
exports.sendQuote=async(req,res)=>{try{if(!uid(req))return res.status(401).json({status:false,code:'AUTH_REQUIRED'});const data=await Transfer.createSendQuote(uid(req),req.body||{});return res.status(201).json({status:true,message:'Send quote created. Review destination, network, amount and fees.',data});}catch(e){return error(res,e);}};
exports.send=async(req,res)=>{const userId=uid(req);if(!userId)return res.status(401).json({status:false,code:'AUTH_REQUIRED'});const pin=String(req.body?.transactionPin||'');if(!/^\d{4}$/.test(pin))return res.status(401).json({status:false,code:'PIN_REQUIRED',message:'A valid 4-digit transaction PIN is required.'});try{const check=await verifyTransactionPin(userId,pin);if(!check?.ok)return res.status(401).json({status:false,code:check?.code||'PIN_INVALID',message:check?.code==='PIN_LOCKED'?'Transaction PIN temporarily locked.':'Incorrect transaction PIN.',lockedUntil:check?.lockedUntil||null});const data=await Transfer.submitSend(userId,req.body||{});return res.status(data.status==='SUCCESS'?200:202).json({status:true,message:data.status==='SUCCESS'?'Crypto withdrawal completed.':data.status==='FAILED'?'Crypto withdrawal failed.':'Crypto withdrawal submitted or awaiting confirmation; do not submit again.',data});}catch(e){return error(res,e);}};
exports.sendStatus=async(req,res)=>{try{const data=await Transfer.getSend(uid(req),req.params.requestId);return res.json({status:true,data});}catch(e){return error(res,e);}};
exports.requery=async(req,res)=>{try{const data=await Transfer.requery(uid(req),req.params.requestId);return res.json({status:true,message:'Withdrawal status checked.',data});}catch(e){return error(res,e);}};
