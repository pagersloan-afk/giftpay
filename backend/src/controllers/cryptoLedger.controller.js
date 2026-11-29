'use strict';
const Ledger = require('../services/cryptoLedger.service');

function errorResponse(res, error) {
  const map = {
    AUTH_REQUIRED: 401, INVALID_ASSET: 400, INVALID_AMOUNT: 400, AMOUNT_PRECISION_EXCEEDED: 400,
    INVALID_OPERATION_ID: 400, CRYPTO_WALLET_NOT_FOUND: 404, INSUFFICIENT_CRYPTO_BALANCE: 400,
    RESERVE_AMOUNT_MISMATCH: 409, ORIGINAL_OPERATION_REQUIRED: 400,
  };
  const code = error?.message || 'CRYPTO_LEDGER_ERROR';
  const statusCode = map[code] || 500;
  return res.status(statusCode).json({ status: false, code, message: statusCode === 500 ? 'Unable to retrieve crypto wallet data.' : code.replaceAll('_', ' ').toLowerCase() });
}
exports.wallets = async (req, res) => {
  try { return res.json({ status: true, data: await Ledger.getWallets(req.user.uid) }); }
  catch (e) { return errorResponse(res, e); }
};
exports.wallet = async (req, res) => {
  try { return res.json({ status: true, data: await Ledger.getWallet(req.user.uid, req.params.asset) }); }
  catch (e) { return errorResponse(res, e); }
};
exports.history = async (req, res) => {
  try { return res.json({ status: true, data: await Ledger.getHistory(req.user.uid, req.query.limit) }); }
  catch (e) { return errorResponse(res, e); }
};
