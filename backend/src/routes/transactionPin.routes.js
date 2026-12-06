const express = require('express');
const router = express.Router();

const authMiddleware = require('../middleware/authMiddleware');
const { setTransactionPin } = require('../controllers/security.controller');
const { verifyTransactionPinForUnlock } = require('../controllers/transactionPin.controller');

router.post('/transaction-pin/set', authMiddleware, setTransactionPin);
router.post('/transaction-pin/verify', authMiddleware, verifyTransactionPinForUnlock);

module.exports = router;
