const { verifyTransactionPin } = require("../services/transactionPin.service");

module.exports = async function transactionPinMiddleware(req, res, next) {
  const userId = String(req.user?.uid || "").trim();
  const transactionPin = String(req.body?.transactionPin || "").trim();

  if (!userId) {
    return res.status(401).json({
      status: false,
      code: "AUTH_REQUIRED",
      message: "Please sign in again.",
    });
  }

  if (!/^\d{4}$/.test(transactionPin)) {
    return res.status(401).json({
      status: false,
      code: "PIN_REQUIRED",
      message: "Enter your 4-digit transaction PIN.",
    });
  }

  try {
    const result = await verifyTransactionPin(userId, transactionPin);
    if (!result.ok) {
      const statusCode = result.code === "PIN_LOCKED" ? 423
        : result.code === "PIN_NOT_SET" ? 409 : 401;
      const messages = {
        PIN_LOCKED: "Transaction PIN temporarily locked. Try again later.",
        PIN_NOT_SET: "Set your transaction PIN before making this payment.",
        PIN_INVALID: "Incorrect transaction PIN.",
        PIN_REQUIRED: "Enter your 4-digit transaction PIN.",
      };
      return res.status(statusCode).json({
        status: false,
        code: result.code || "PIN_INVALID",
        message: messages[result.code] || "Transaction PIN verification failed.",
        attemptsRemaining: result.attemptsRemaining,
        lockedUntil: result.lockedUntil,
      });
    }

    req.transactionPinVerified = true;
    return next();
  } catch (error) {
    console.error("[TRANSACTION PIN MIDDLEWARE]", error.message || error);
    return res.status(500).json({
      status: false,
      code: "PIN_VERIFY_FAILED",
      message: "Unable to verify your transaction PIN right now.",
    });
  }
};
