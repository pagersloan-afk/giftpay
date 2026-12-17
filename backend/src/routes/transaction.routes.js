const express = require("express");
const authMiddleware = require("../middleware/authMiddleware");
const router = express.Router();

const {
  getTransactionHistory,
} = require("../../controllers/transaction.controller");


// Unified transaction history
router.get("/transaction-history", authMiddleware, getTransactionHistory);

module.exports = router;
