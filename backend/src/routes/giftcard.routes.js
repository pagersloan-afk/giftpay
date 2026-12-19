const express = require("express");
const {
  buyGiftCard,
  quoteGiftCard,
} = require("../controllers/giftcard.controller");

const router = express.Router();
const authMiddleware = require("../middleware/authMiddleware");
const transactionPinMiddleware = require("../middleware/transactionPinMiddleware");

// BUY GIFT CARD — wallet debit requires a verified user and transaction PIN.
router.post("/buy", authMiddleware, transactionPinMiddleware, buyGiftCard);

// GET NGN QUOTE (FX preview)
router.post("/quote", quoteGiftCard);

module.exports = router;
