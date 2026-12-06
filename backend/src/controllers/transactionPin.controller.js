const { verifyTransactionPin } = require('../services/transactionPin.service');

exports.verifyTransactionPinForUnlock = async (req, res) => {
  try {
    const userId = req.user?.uid;
    const transactionPin = String(req.body?.transactionPin ?? '').trim();

    if (!userId) {
      return res.status(401).json({ status: false, code: 'AUTH_REQUIRED', message: 'Please sign in again.' });
    }
    if (!/^\d{4}$/.test(transactionPin)) {
      return res.status(400).json({ status: false, code: 'PIN_REQUIRED', message: 'Enter your 4-digit transaction PIN.' });
    }

    const result = await verifyTransactionPin(userId, transactionPin);
    if (!result.ok) {
      const statusCode = result.code === 'PIN_LOCKED' ? 423 : result.code === 'PIN_NOT_SET' ? 409 : 401;
      const messages = {
        PIN_LOCKED: 'PIN verification is temporarily locked. Try again later.',
        PIN_NOT_SET: 'You have not set a transaction PIN. Set one before using app lock.',
        PIN_INVALID: 'Incorrect transaction PIN.',
        PIN_REQUIRED: 'Enter your 4-digit transaction PIN.',
      };
      return res.status(statusCode).json({ status: false, code: result.code, message: messages[result.code] || 'PIN verification failed.', attemptsRemaining: result.attemptsRemaining, lockedUntil: result.lockedUntil });
    }

    return res.status(200).json({ status: true, message: 'PIN verified.' });
  } catch (error) {
    console.error('App-lock PIN verification failed:', error.message);
    return res.status(500).json({ status: false, code: 'PIN_VERIFY_FAILED', message: 'Unable to verify your PIN right now.' });
  }
};
