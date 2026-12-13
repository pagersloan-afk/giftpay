const express = require("express");
const router = express.Router();
const authMiddleware = require("../middleware/authMiddleware");
const {
  listMerchantApplications,
  reviewMerchantCategoryApplication,
  reviewFoodMerchantApplication,
} = require("../controllers/foodMerchantAdmin.controller");

router.get("/merchant-applications", authMiddleware, listMerchantApplications);
router.post("/merchant-applications/:applicationId/review", authMiddleware, reviewMerchantCategoryApplication);
// Legacy route retained for existing admin clients.
router.post("/merchant/:uid/review", authMiddleware, reviewFoodMerchantApplication);
module.exports = router;
