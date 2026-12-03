'use strict';
const express=require('express');
const c=require('../controllers/cryptoTrade.controller');
const transfer=require('../controllers/cryptoTransfer.controller');
const router=express.Router();
router.get('/customer/status',c.customerStatus);
router.post('/quote/buy',c.buyQuote);
router.post('/quote/sell',c.sellQuote);
router.post('/buy',c.buy);
router.post('/sell',c.sell);
router.get('/history',c.history);
router.get('/trades/:reference',c.tradeStatus);
router.post('/trades/:reference/requery',c.requery);
// Crypto receive address preview (shared profile address; not customer-credit enabled).
router.get('/receive/:asset',transfer.receiveAddress);
router.get('/send/networks/:asset',transfer.networks);
// Customer-authorized crypto withdrawal.
router.post('/send/quote',transfer.sendQuote);
router.post('/send',transfer.send);
router.get('/send/:requestId',transfer.sendStatus);
router.post('/send/:requestId/requery',transfer.requery);
module.exports=router;
