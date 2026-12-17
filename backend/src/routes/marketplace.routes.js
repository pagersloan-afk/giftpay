const express = require("express");
const multer = require("multer");
const authMiddleware = require("../middleware/authMiddleware");
const controller = require("../controllers/marketplace.controller");
const orders = require("../controllers/marketplaceOrders.controller");
const marketplaceAdmin = require("../controllers/marketplaceAdmin.controller");

const router = express.Router();
const imageUpload = multer({
  storage: multer.memoryStorage(),
  limits: { fileSize: 8 * 1024 * 1024, files: 1 },
  fileFilter: (_req, file, callback) => {
    const allowed = new Set(["image/jpeg", "image/png", "image/webp"]);
    if (!allowed.has(String(file.mimetype || "").toLowerCase())) {
      return callback(new Error("Only JPG, PNG, and WebP images are supported"));
    }
    callback(null, true);
  },
});
function parseProductImage(req, res, next) {
  imageUpload.single("image")(req, res, (error) => {
    if (error) return res.status(400).json({ status: false, message: error.message || "Unable to accept this image" });
    next();
  });
}

router.get("/categories", controller.getCategories);
router.get("/products", controller.listPublicProducts);
router.get("/store/:uid", controller.getPublicStore);

// Authenticated customer checkout and order history.
function logCheckoutRequest(req, res, next) {
  console.info('[Marketplace checkout] HTTP request received', {
    method: req.method,
    path: req.originalUrl,
    hasAuthorization: Boolean(req.headers.authorization),
  });
  res.on('finish', () => {
    console.info('[Marketplace checkout] HTTP response sent', {
      statusCode: res.statusCode,
    });
  });
  next();
}

router.post("/checkout", logCheckoutRequest, authMiddleware, orders.createCheckout);
router.get("/orders", authMiddleware, orders.listCustomerOrders);
router.get("/orders/checkout/:checkoutId", authMiddleware, orders.getCustomerCheckoutReceipt);
router.post("/orders/:orderId/cancel", authMiddleware, orders.cancelCustomerOrder);
router.get("/orders/:orderId/delivery-code", authMiddleware, orders.getCustomerDeliveryCode);
// Seller-scoped order management. Every query/update is restricted to the authenticated seller UID.
router.get("/seller/orders", authMiddleware, orders.listSellerOrders);
router.post("/seller/orders/:orderId/confirm-delivery", authMiddleware, orders.confirmSellerDelivery);
router.patch("/seller/orders/:orderId", authMiddleware, orders.updateSellerOrder);
router.get("/seller/settlement", authMiddleware, orders.getSellerSettlement);
router.post("/seller/settlement/payout-requests", authMiddleware, orders.requestSellerPayout);

router.get("/seller/products", authMiddleware, controller.getSellerProducts);
router.get("/seller/store", authMiddleware, controller.getSellerStore);
router.post("/seller/products", authMiddleware, controller.createProduct);
router.patch("/seller/products/:productId", authMiddleware, controller.updateProduct);
router.put("/seller/store", authMiddleware, controller.saveSellerStore);
router.post("/seller/product-image", authMiddleware, parseProductImage, controller.uploadProductImage);

// Marketplace administration. These endpoints require both a valid Firebase
// ID token and an administrator flag on users/{uid}; client-side navigation
// is not treated as an authorization boundary.
async function marketplaceAdminOnly(req, res, next) {
  try {
    const allowed = await marketplaceAdmin.requireMarketplaceAdmin(req, res);
    if (allowed) return next();
  } catch (error) {
    console.error("[Marketplace admin] Authorization check failed:", error.message || error);
    return res.status(503).json({ status: false, message: "Unable to verify administrator access." });
  }
}

router.get("/admin/overview", authMiddleware, marketplaceAdminOnly, marketplaceAdmin.overview);
router.get("/admin/products", authMiddleware, marketplaceAdminOnly, marketplaceAdmin.listProducts);
router.patch("/admin/products/:productId/moderation", authMiddleware, marketplaceAdminOnly, marketplaceAdmin.moderateProduct);
router.get("/admin/stores", authMiddleware, marketplaceAdminOnly, marketplaceAdmin.listStores);
router.patch("/admin/stores/:storeId/moderation", authMiddleware, marketplaceAdminOnly, marketplaceAdmin.moderateStore);
router.get("/admin/orders", authMiddleware, marketplaceAdminOnly, marketplaceAdmin.listOrders);

module.exports = router;
