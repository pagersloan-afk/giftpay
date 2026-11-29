'use strict';
const express = require('express');
const controller = require('../controllers/cryptoLedger.controller');
const router = express.Router();

// Mounted beneath /api/crypto, which is already protected by Firebase auth.
router.get('/wallet', controller.wallets);
router.get('/wallet/:asset', controller.wallet);
router.get('/ledger/history', controller.history);
module.exports = router;
