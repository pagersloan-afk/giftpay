const express = require("express");
const authMiddleware = require("../middleware/authMiddleware");
const multer = require("multer");
const {
  getMenu, getMerchantAccess, getRestaurantSettings, updateRestaurantSettings, getFoodPayoutBanks,
  listMerchantMenu, uploadMenuImage, createMenuItem, updateMenuItem,
  listMyOrders, getMyOrder, listMerchantOrders,
  updateOrderStatus, confirmDelivery, getDeliveryCode,
} = require("../controllers/food.controller");
const { getPublicRestaurantProfile } = require("../controllers/food.public.controller");
const { applyForFoodMerchant } = require("../controllers/foodMerchantApplication.controller");
const router = express.Router();

const foodImageUpload = multer({
  storage: multer.memoryStorage(),
  limits: { fileSize: 5 * 1024 * 1024, files: 1 },
  fileFilter: (_req, file, callback) => {
    const allowed = new Set(["image/jpeg", "image/png", "image/webp"]);
    if (!allowed.has(String(file.mimetype || "").toLowerCase())) {
      return callback(new Error("Only JPG, PNG, and WebP images are supported"));
    }
    callback(null, true);
  },
});
const parseFoodImage = (req, res, next) => {
  foodImageUpload.single("image")(req, res, (err) => {
    if (err) return res.status(400).json({ status: false, message: err.message || "Unable to accept this image" });
    next();
  });
};

// All food endpoints require a verified Firebase ID token.
router.use(authMiddleware);
router.get("/menu", getMenu);
router.get("/restaurant/profile", getPublicRestaurantProfile);
// New food purchases must use the shared marketplace checkout so food and
// non-food items share one wallet reservation and one parent receipt. Keep the
// GET/status/delivery routes below for existing foodOrders records.
router.post("/orders", (_req, res) => res.status(410).json({
  status: false,
  code: "UNIFIED_CHECKOUT_REQUIRED",
  message: "Food orders now use GiftPay Marketplace checkout. Add food to your Marketplace cart and complete one secure checkout.",
}));
router.get("/orders", listMyOrders);
router.get("/orders/:orderId", getMyOrder);
router.get("/orders/:orderId/delivery-code", getDeliveryCode);
router.post("/orders/:orderId/confirm-delivery", confirmDelivery);
router.get("/merchant/access", getMerchantAccess);
router.post("/merchant/apply", applyForFoodMerchant);
router.get("/merchant/settings", getRestaurantSettings);
router.get("/merchant/payout-banks", getFoodPayoutBanks);
router.patch("/merchant/settings", updateRestaurantSettings);
router.get("/merchant/menu", listMerchantMenu);
router.post("/merchant/menu-image", parseFoodImage, uploadMenuImage);
router.get("/merchant/orders", listMerchantOrders);
router.patch("/merchant/orders/:orderId/status", updateOrderStatus);
router.post("/merchant/menu", createMenuItem);
router.patch("/merchant/menu/:itemId", updateMenuItem);
module.exports = router;
