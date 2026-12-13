const admin = require("firebase-admin");
const crypto = require("crypto");
const { createClient } = require("@supabase/supabase-js");

const db = admin.firestore();
const FieldValue = admin.firestore.FieldValue;
const SELLERS = "foodMerchants"; // Preserve existing approved food merchant records.
const PRODUCTS = "marketplaceProducts";
const STORES = "marketplaceStores";

const CATEGORIES = [
  { id: "food", name: "Food & Restaurants", subcategories: ["Restaurants", "Fast Food", "Bakery", "Catering", "Home-cooked Meals", "Drinks"] },
  { id: "fashion", name: "Fashion & Lifestyle", subcategories: ["Clothing", "Shoes", "Bags", "Watches", "Jewellery", "Accessories"] },
  { id: "groceries", name: "Groceries & Supermarket", subcategories: ["Foodstuffs", "Fruits & Vegetables", "Beverages", "Frozen Foods", "Household Essentials"] },
  { id: "electronics", name: "Electronics & Gadgets", subcategories: ["Phones", "Computers", "Accessories", "Home Appliances", "Audio"] },
  { id: "health_medical", name: "Health & Medical", subcategories: ["Pharmacy", "Medical Equipment", "Medical Supplies", "Wellness"] },
  { id: "home_living", name: "Home & Living", subcategories: ["Furniture", "Kitchenware", "Home Appliances", "Decor", "Bedding"] },
  { id: "beauty", name: "Beauty & Personal Care", subcategories: ["Skincare", "Haircare", "Cosmetics", "Fragrances", "Personal Care"] },
  { id: "services", name: "Services & Professionals", subcategories: ["Repairs", "Cleaning", "Beauty Services", "Maintenance", "Professional Services"] },
  { id: "automobiles", name: "Automobiles & Vehicles", subcategories: ["Cars", "SUVs", "Trucks", "Buses", "Motorcycles", "Commercial Vehicles", "Vehicle Parts"] },
];

const VALID_CATEGORIES = new Set(CATEGORIES.map((item) => item.id));
const MAX_IMAGES = 12;

function clean(value, max = 500) {
  return String(value ?? "").trim().slice(0, max);
}
function fail(res, status, message) {
  return res.status(status).json({ status: false, message });
}
function uidOf(req) {
  return String(req.user?.uid || "");
}
function positiveMoney(value) {
  const amount = Number(value);
  if (!Number.isFinite(amount) || amount <= 0 || amount > 100000000000) return null;
  return Math.round((amount + Number.EPSILON) * 100) / 100;
}
function validHttpsUrl(value) {
  try { return new URL(value).protocol === "https:"; } catch (_) { return false; }
}
async function getApprovedSeller(uid, storefrontId = "") {
  const selectedId = clean(storefrontId, 180);
  if (selectedId && !selectedId.startsWith("legacy_")) {
    const storeSnap = await db.collection("merchantStorefronts").doc(selectedId).get();
    if (!storeSnap.exists) return null;
    const store = storeSnap.data() || {};
    return store.merchantUid === uid && store.status === "approved" && store.isActive !== false
      ? { ...store, storefrontId: selectedId, storeName: store.storeName || "GiftPay Store" }
      : null;
  }
  const snap = await db.collection(SELLERS).doc(uid).get();
  if (!snap.exists) return null;
  const seller = snap.data() || {};
  return seller.status === "approved" && seller.isActive !== false ? {
    ...seller, storefrontId: selectedId || seller.storefrontId || `legacy_${seller.businessCategory || "food"}_${uid}`,
    category: seller.businessCategory || "food", storeName: seller.storeName || seller.businessName || seller.restaurantName || "GiftPay Food",
  } : null;
}
function normalizeProduct(doc) {
  const data = doc.data() || {};
  return { id: doc.id, ...data };
}
function validateCategoryAttributes(category, attributes) {
  const a = attributes && typeof attributes === "object" && !Array.isArray(attributes) ? attributes : {};
  if (category === "automobiles") {
    const year = Number(a.year);
    if (a.year !== undefined && (!Number.isInteger(year) || year < 1900 || year > new Date().getFullYear() + 1)) {
      return "Enter a valid vehicle year";
    }
    if (a.mileage !== undefined && (!Number.isFinite(Number(a.mileage)) || Number(a.mileage) < 0)) {
      return "Mileage must be zero or greater";
    }
    for (const key of ["make", "model"]) {
      if (!clean(a[key], 80)) return `Vehicle ${key} is required`;
    }
    for (const key of ["transmission", "fuelType", "condition", "bodyStyle", "exteriorColor", "registrationStatus"]) {
      if (a[key] !== undefined && clean(a[key], 60).length === 0) return `Vehicle ${key} cannot be empty`;
    }
    if (a.engineCapacity !== undefined && (!Number.isFinite(Number(a.engineCapacity)) || Number(a.engineCapacity) <= 0)) {
      return "Engine capacity must be a positive number";
    }
  }
  if (category === "fashion" && a.sizes !== undefined && !Array.isArray(a.sizes)) return "sizes must be an array";
  if (category === "electronics" && a.warranty !== undefined && typeof a.warranty !== "string") return "warranty must be text";
  return null;
}

async function getCategories(_req, res) {
  return res.json({ status: true, categories: CATEGORIES });
}

async function listPublicProducts(req, res) {
  try {
    const category = clean(req.query.category, 60);
    const search = clean(req.query.search, 100).toLowerCase();
    const limit = Math.min(Math.max(Number(req.query.limit) || 40, 1), 100);
    if (category && !VALID_CATEGORIES.has(category)) return fail(res, 400, "Invalid marketplace category");

    // Marketplace products and the established Food Merchant menu live in
    // different Firestore collections and use different image buckets.
    // Read both sources here so All and Food & Restaurants show the same
    // approved, active food listings without migrating or duplicating them.
    const includeFood = !category || category === "food";
    const [marketSnap, foodSnap] = await Promise.all([
      db.collection(PRODUCTS).where("active", "==", true).limit(300).get(),
      includeFood ? db.collection("foodMenu").where("active", "==", true).limit(300).get() : Promise.resolve(null),
    ]);

    let products = marketSnap.docs.map(normalizeProduct)
      .filter((p) => p.status === "published" && p.inStock !== false);
    if (category) products = products.filter((p) => p.category === category);

    if (foodSnap) {
      const foodRows = foodSnap.docs.map((doc) => ({ id: doc.id, ...doc.data() }));
      const ownerUids = [...new Set(foodRows
        .map((item) => clean(item.merchantUid || item.createdBy, 180))
        .filter(Boolean))];
      const profiles = new Map();
      await Promise.all(ownerUids.map(async (uid) => {
        try {
          const [merchantSnap, settingsSnap] = await Promise.all([
            db.collection(SELLERS).doc(uid).get(),
            db.collection("foodRestaurantSettings").doc(uid).get(),
          ]);
          const merchant = merchantSnap.exists ? merchantSnap.data() || {} : {};
          const settings = settingsSnap.exists ? settingsSnap.data() || {} : {};
          const legacyOwner = clean(process.env.FOOD_MERCHANT_UID, 180) === uid;
          const approved = (merchant.status === "approved" && merchant.isActive !== false &&
            (!merchant.businessCategory || merchant.businessCategory === "food")) || legacyOwner;
          profiles.set(uid, approved ? {
            storeName: clean(settings.restaurantName || merchant.restaurantName || merchant.businessName || "GiftPay Food restaurant", 120),
            restaurantName: clean(settings.restaurantName || merchant.restaurantName || merchant.businessName || "GiftPay Food restaurant", 120),
            restaurantLogoUrl: clean(settings.logoUrl || merchant.logoUrl, 1000),
            restaurantDescription: clean(settings.description || merchant.description, 1000),
            restaurantAcceptingOrders: settings.acceptingOrders !== false && merchant.acceptingOrders !== false,
          } : null);
        } catch (error) {
          console.warn("[MARKETPLACE] Food merchant profile lookup failed:", error.message || error);
          profiles.set(uid, null);
        }
      }));

      const foodProducts = foodRows.map((item) => {
        const owner = clean(item.merchantUid || item.createdBy, 180);
        const profile = profiles.get(owner);
        if (!profile || profile.restaurantAcceptingOrders === false) return null;
        const imageUrl = clean(item.imageUrl || item.image || "", 2000);
        return {
          ...item,
          // Keep the original foodMenu document ID: the existing Food detail,
          // chat and ordering endpoints expect this ID and merchantUid.
          id: item.id,
          source: "food",
          isFoodMenuItem: true,
          foodMenuItemId: item.id,
          merchantUid: owner,
          category: "food",
          categoryName: "Food & Restaurants",
          subcategory: clean(item.category || "Meals", 80),
          storeName: profile.storeName,
          restaurantName: profile.restaurantName,
          description: clean(item.description, 1000),
          imageUrl,
          images: imageUrl ? [imageUrl] : [],
          price: Number(item.price || 0),
          inStock: true,
          status: "published",
        };
      }).filter(Boolean);
      products = products.concat(foodProducts);
    }

    if (search) products = products.filter((p) =>
      `${p.name || ""} ${p.description || ""} ${p.brand || ""} ${p.categoryName || ""} ${p.storeName || ""} ${p.attributes?.make || ""} ${p.attributes?.model || ""}`.toLowerCase().includes(search)
    );
    products.sort((a, b) => {
      const millis = (v) => v && typeof v.toMillis === "function" ? v.toMillis() : Number(v || 0);
      return millis(b.createdAt) - millis(a.createdAt);
    });
    return res.json({ status: true, products: products.slice(0, limit) });
  } catch (error) {
    console.error("Marketplace product listing error:", error.message || error);
    return fail(res, 500, "Unable to load marketplace products");
  }
}

async function getPublicStore(req, res) {
  try {
    const requestedId = clean(req.params.uid, 180);
    const storefrontSnap = await db.collection("merchantStorefronts").doc(requestedId).get();
    const storefront = storefrontSnap.exists ? storefrontSnap.data() || {} : null;
    const uid = storefront ? clean(storefront.merchantUid, 180) : requestedId;
    const seller = await getApprovedSeller(uid, storefront ? requestedId : "");
    if (!seller) return fail(res, 404, "Store not found");
    const storeSnap = await db.collection(STORES).doc(storefront ? requestedId : uid).get();
    const store = storeSnap.exists ? storeSnap.data() || {} : {};
    const productsSnap = await db.collection(PRODUCTS).where("merchantUid", "==", uid).limit(300).get();
    const products = productsSnap.docs.map(normalizeProduct).filter((p) =>
      p.status === "published" && p.active === true && p.inStock !== false &&
      (storefront ? (p.storefrontId === requestedId || (!p.storefrontId && p.category === (seller.category || seller.businessCategory))) : (!p.storefrontId || p.storefrontId === seller.storefrontId))
    );
    return res.json({
      status: true,
      store: {
        merchantUid: uid,
        storefrontId: storefront ? requestedId : seller.storefrontId,
        storeName: clean(store.storeName || seller.storeName || seller.businessName || seller.restaurantName || "GiftPay Seller", 120),
        description: clean(store.description || seller.description, 1000),
        category: seller.category || seller.businessCategory || "food",
        logoUrl: clean(store.logoUrl, 1000),
        coverUrl: clean(store.coverUrl, 1000),
        address: clean(store.address || seller.address, 300),
        phone: clean(store.phone || seller.phone, 30),
      },
      products,
    });
  } catch (error) {
    console.error("Marketplace store error:", error.message || error);
    return fail(res, 500, "Unable to load this store");
  }
}

async function getSellerProducts(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, "Authentication required");
  const storefrontId = clean(req.query.storefrontId, 180);
  const seller = await getApprovedSeller(uid, storefrontId);
  if (!seller) return fail(res, 403, "Approved storefront access required");
  try {
    const snap = await db.collection(PRODUCTS).where("merchantUid", "==", uid).limit(300).get();
    const products = snap.docs.map(normalizeProduct).filter((p) => storefrontId ? (p.storefrontId === storefrontId || (!p.storefrontId && p.category === (seller.category || seller.businessCategory))) : (!p.storefrontId || p.storefrontId === seller.storefrontId)).sort((a, b) => {
      const millis = (v) => v && typeof v.toMillis === "function" ? v.toMillis() : 0;
      return millis(b.createdAt) - millis(a.createdAt);
    });
    return res.json({ status: true, products });
  } catch (error) {
    console.error("Seller products error:", error.message || error);
    return fail(res, 500, "Unable to load your products");
  }
}

async function saveSellerStore(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, "Authentication required");
  const storefrontId = clean(req.body?.storefrontId, 180);
  const seller = await getApprovedSeller(uid, storefrontId);
  if (!seller) return fail(res, 403, "Approved storefront access required");
  const storeName = clean(req.body?.storeName, 120);
  const description = clean(req.body?.description, 1000);
  const address = clean(req.body?.address, 300);
  const phone = clean(req.body?.phone, 30);
  const logoUrl = clean(req.body?.logoUrl, 1000);
  const coverUrl = clean(req.body?.coverUrl, 1000);
  if (storeName.length < 2) return fail(res, 400, "Store name must contain at least 2 characters");
  for (const url of [logoUrl, coverUrl]) {
    if (url && !validHttpsUrl(url)) return fail(res, 400, "Store image URLs must use HTTPS");
  }
  try {
    const now = FieldValue.serverTimestamp();
    const storeRef = db.collection(STORES).doc(storefrontId || uid);
    const existingStore = await storeRef.get();
    await storeRef.set({
      merchantUid: uid, storefrontId: storefrontId || seller.storefrontId || `legacy_${seller.category || seller.businessCategory || 'food'}_${uid}`,
      category: seller.category || seller.businessCategory || "food",
      storeName, description, address, phone, logoUrl, coverUrl,
      updatedAt: now,
      ...(existingStore.exists ? {} : { createdAt: now }),
    }, { merge: true });
    return res.json({ status: true, message: "Store profile saved" });
  } catch (error) {
    console.error("Save seller store error:", error.message || error);
    return fail(res, 500, "Unable to save your store profile");
  }
}

async function createProduct(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, "Authentication required");
  const storefrontId = clean(req.body?.storefrontId, 180);
  const seller = await getApprovedSeller(uid, storefrontId);
  if (!seller) return fail(res, 403, "Approved storefront access required");
  const name = clean(req.body?.name, 140);
  const description = clean(req.body?.description, 3000);
  const category = clean(req.body?.category, 60);
  const subcategory = clean(req.body?.subcategory, 100);
  const price = positiveMoney(req.body?.price);
  const currency = clean(req.body?.currency || "NGN", 3).toUpperCase();
  const images = Array.isArray(req.body?.images) ? req.body.images.map((v) => clean(v, 1000)).filter(Boolean).slice(0, MAX_IMAGES) : [];
  const attributes = req.body?.attributes && typeof req.body.attributes === "object" && !Array.isArray(req.body.attributes) ? req.body.attributes : {};
  const stockValue = req.body?.stockQuantity === undefined || req.body?.stockQuantity === null || req.body?.stockQuantity === "" ? null : Number(req.body.stockQuantity);
  if (name.length < 2) return fail(res, 400, "Product name must contain at least 2 characters");
  if (!VALID_CATEGORIES.has(category)) return fail(res, 400, "Select a valid marketplace category");
  if (category !== (seller.category || seller.businessCategory || "food")) return fail(res, 403, "This category is not approved for the selected storefront");
  if (price === null) return fail(res, 400, "Enter a valid price greater than zero");
  if (!["NGN", "USD", "GBP", "EUR"].includes(currency)) return fail(res, 400, "Unsupported currency");
  if (images.length > MAX_IMAGES || images.some((url) => !validHttpsUrl(url))) return fail(res, 400, "Product images must be valid HTTPS URLs");
  if (stockValue !== null && (!Number.isInteger(stockValue) || stockValue < 0 || stockValue > 100000000)) return fail(res, 400, "Stock quantity must be a non-negative whole number");
  const attributeError = validateCategoryAttributes(category, attributes);
  if (attributeError) return fail(res, 400, attributeError);
  try {
    const ref = db.collection(PRODUCTS).doc();
    const categoryName = CATEGORIES.find((c) => c.id === category)?.name || category;
    const now = FieldValue.serverTimestamp();
    const product = {
      merchantUid: uid, storefrontId: storefrontId || seller.storefrontId || `legacy_${seller.category || seller.businessCategory || 'food'}_${uid}`,
      storeName: clean(seller.storeName || seller.businessName || seller.restaurantName || "GiftPay Seller", 120),
      name, description, category, categoryName, subcategory,
      brand: clean(attributes.brand || attributes.make || "", 80),
      price, currency, images, imageUrl: images[0] || "",
      stockQuantity: stockValue, inStock: stockValue === null ? true : stockValue > 0,
      attributes, active: req.body?.active !== false, status: "published",
      createdAt: now, updatedAt: now,
    };
    await ref.set(product);
    return res.status(201).json({ status: true, product: { id: ref.id, ...product } });
  } catch (error) {
    console.error("Create marketplace product error:", error.message || error);
    return fail(res, 500, "Unable to publish this product");
  }
}

async function updateProduct(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, "Authentication required");
  const storefrontId = clean(req.body?.storefrontId || req.query.storefrontId, 180);
  const seller = await getApprovedSeller(uid, storefrontId);
  if (!seller) return fail(res, 403, "Approved storefront access required");
  const productId = clean(req.params.productId, 180);
  if (!productId) return fail(res, 400, "Product ID is required");
  try {
    const ref = db.collection(PRODUCTS).doc(productId);
    const snap = await ref.get();
    if (!snap.exists || snap.data()?.merchantUid !== uid || (storefrontId && snap.data()?.storefrontId && snap.data()?.storefrontId !== storefrontId)) return fail(res, 404, "Product not found");
    const body = req.body || {};
    const update = { updatedAt: FieldValue.serverTimestamp() };
    if (body.name !== undefined) {
      update.name = clean(body.name, 140);
      if (update.name.length < 2) return fail(res, 400, "Invalid product name");
    }
    if (body.description !== undefined) update.description = clean(body.description, 3000);
    if (body.price !== undefined) {
      update.price = positiveMoney(body.price);
      if (update.price === null) return fail(res, 400, "Invalid product price");
    }
    if (body.active !== undefined) {
      if (typeof body.active !== "boolean") return fail(res, 400, "active must be true or false");
      update.active = body.active;
    }
    if (body.stockQuantity !== undefined) {
      const n = body.stockQuantity === null ? null : Number(body.stockQuantity);
      if (n !== null && (!Number.isInteger(n) || n < 0)) return fail(res, 400, "Invalid stock quantity");
      update.stockQuantity = n;
      update.inStock = n === null ? true : n > 0;
    }
    if (body.images !== undefined) {
      if (!Array.isArray(body.images) || body.images.length > MAX_IMAGES || body.images.some((u) => !validHttpsUrl(clean(u, 1000)))) {
        return fail(res, 400, "Invalid product images");
      }
      update.images = body.images.map((u) => clean(u, 1000));
      update.imageUrl = update.images[0] || "";
    }
    if (body.attributes !== undefined) {
      const category = String(snap.data()?.category || "");
      const error = validateCategoryAttributes(category, body.attributes);
      if (error) return fail(res, 400, error);
      update.attributes = body.attributes;
    }
    await ref.update(update);
    return res.json({ status: true, message: "Product updated" });
  } catch (error) {
    console.error("Update marketplace product error:", error.message || error);
    return fail(res, 500, "Unable to update this product");
  }
}



async function uploadProductImage(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, "Authentication required");
  const storefrontId = clean(req.body?.storefrontId, 180);
  const seller = await getApprovedSeller(uid, storefrontId);
  if (!seller) return fail(res, 403, "Approved storefront access required");
  if (!req.file) return fail(res, 400, "Choose an image to upload");
  const mimeType = String(req.file.mimetype || "").toLowerCase();
  const extByType = { "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp" };
  const ext = extByType[mimeType];
  if (!ext) return fail(res, 400, "Only JPG, PNG, and WebP images are supported");
  const supabaseUrl = String(process.env.SUPABASE_URL || "").trim();
  const serviceRoleKey = String(process.env.SUPABASE_SERVICE_ROLE_KEY || "").trim();
  const bucketName = String(process.env.SUPABASE_MARKETPLACE_BUCKET || process.env.SUPABASE_FOOD_BUCKET || "marketplace-products").trim();
  if (!supabaseUrl || !serviceRoleKey || !bucketName) return fail(res, 503, "Marketplace image storage is not configured");
  try {
    const supabase = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false, autoRefreshToken: false } });
    const safeStoreId = (storefrontId || seller.storefrontId || "legacy").replace(/[^A-Za-z0-9_-]/g, "_");
    const objectPath = `${uid}/${safeStoreId}/${crypto.randomUUID()}.${ext}`;
    const { error } = await supabase.storage.from(bucketName).upload(objectPath, req.file.buffer, {
      contentType: mimeType, cacheControl: "3600", upsert: false,
    });
    if (error) {
      console.error("Marketplace image upload error:", error.message || error);
      return fail(res, 502, "Unable to upload product image");
    }
    const { data } = supabase.storage.from(bucketName).getPublicUrl(objectPath);
    if (!data?.publicUrl) return fail(res, 500, "Image uploaded but its URL could not be generated");
    return res.status(201).json({ status: true, imageUrl: data.publicUrl, storagePath: objectPath });
  } catch (error) {
    console.error("Marketplace image upload error:", error.message || error);
    return fail(res, 500, "Unable to upload product image");
  }
}

module.exports = {
  getCategories, listPublicProducts, getPublicStore,
  getSellerProducts, saveSellerStore, createProduct, updateProduct, uploadProductImage,
};
