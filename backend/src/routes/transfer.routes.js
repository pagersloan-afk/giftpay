const express = require('express');
const router = express.Router();
const authMiddleware = require('../middleware/authMiddleware');
const monnify = require('../controllers/transfer.controller');
const paystack = require('../controllers/paystackTransfer.controller');
const flutterwave = require('../controllers/flutterwaveTransfer.controller');
const beneficiaries = require('../controllers/beneficiaries.controller');

// Switch providers without changing Flutter API paths.
const selected = String(process.env.TRANSFER_PROVIDER || 'monnify').trim().toLowerCase();
const controller = selected === 'paystack' ? paystack : selected === 'flutterwave' ? flutterwave : monnify;
if (!['monnify', 'paystack', 'flutterwave'].includes(selected)) {
  console.warn(`Unknown TRANSFER_PROVIDER "${selected}". Falling back to Monnify.`);
}

router.get('/banks', controller.getBanks);
router.get('/recent-beneficiaries', authMiddleware, beneficiaries.getRecentBeneficiaries);
router.post('/resolve-account', authMiddleware, controller.resolveAccount);
router.post('/transfer-to-bank', authMiddleware, controller.transferToBank);
// Dynamic Flutterwave fee quote used by the transfer confirmation dialog.
router.post('/flutterwave-transfer-fee-quote', authMiddleware, flutterwave.getTransferFeeQuote);
router.post('/transfer-authorize', authMiddleware, controller.authorizeTransfer);
router.post('/transfer-resend-otp', authMiddleware, controller.resendTransferOtp);
// Keep this explicitly Monnify-specific endpoint available for existing operations.
router.get('/monnify-wallet-balance', authMiddleware, monnify.getMonnifyWalletBalance);
router.get('/transfer-status/:reference', authMiddleware, controller.getTransferStatus);
// Provider-specific history lookup keeps old Flutterwave receipts available even if the active transfer provider changes.
router.get('/flutterwave-transfer-status/:reference', authMiddleware, flutterwave.getTransferStatus);

module.exports = router;
