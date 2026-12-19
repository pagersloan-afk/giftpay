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
function maskedMerchantUid(uid) {
  const value = String(uid || "");
  return value.length > 8 ? `${value.slice(0, 3)}…${value.slice(-3)}` : "masked";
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

// Public catalogue visibility must follow the current storefront approval and
// moderation state. A suspended seller must not continue to appear through an
// otherwise-active product document.
async function filterProductsForActiveStores(products) {
  if (!products.length) return products;
  const storeIds = [...new Set(products
    .map((p) => clean(p.storefrontId || p.storeId, 180))
    .filter((id) => id && !id.startsWith("legacy_")))];
  const legacyUids = [...new Set(products
    .filter((p) => !clean(p.storefrontId || p.storeId, 180) || clean(p.storefrontId || p.storeId, 180).startsWith("legacy_"))
    .filter((p) => clean(p.category || "food", 60) === "food")
    .map((p) => clean(p.merchantUid || p.sellerUid || p.createdBy || "", 180))
    .filter(Boolean))];
  const [storeSnaps, legacySnaps] = await Promise.all([
    storeIds.length
      ? db.getAll(...storeIds.map((id) => db.collection("merchantStorefronts").doc(id)))
      : Promise.resolve([]),
    legacyUids.length
      ? db.getAll(...legacyUids.map((uid) => db.collection(SELLERS).doc(uid)))
      : Promise.resolve([]),
  ]);
  const storesById = new Map(storeSnaps.map((snap) => [snap.id, snap.exists ? snap.data() || {} : null]));
  const sellersByUid = new Map(legacySnaps.map((snap) => [snap.id, snap.exists ? snap.data() || {} : null]));

  return products.filter((product) => {
    const storefrontId = clean(product.storefrontId || product.storeId, 180);
    const sellerUid = clean(product.merchantUid || product.sellerUid || product.createdBy || "", 180);
    if (storefrontId && !storefrontId.startsWith("legacy_")) {
      const store = storesById.get(storefrontId);
      if (!store || store.status !== "approved" || store.isActive === false) return false;
      return !sellerUid || store.merchantUid === sellerUid;
    }
    if (clean(product.category || "food", 60) !== "food") return false;
    const seller = sellersByUid.get(sellerUid);
    if (seller && seller.status === "approved" && seller.isActive !== false &&
        (!seller.businessCategory || seller.businessCategory === "food")) return true;
    return Boolean(sellerUid && clean(process.env.FOOD_MERCHANT_UID, 180) === sellerUid);
  });
}
function validateCategoryAttributes(category, attributes) {
  if (attributes !== undefined && (!attributes || typeof attributes !== "object" || Array.isArray(attributes))) {
    return "Product attributes must be an object";
  }
  const a = attributes || {};
  const textLimits = {
    brand: 80, make: 80, model: 80, transmission: 60, fuelType: 60,
    condition: 60, bodyStyle: 60, exteriorColor: 60, registrationStatus: 80,
    warranty: 160, modelNumber: 100, compatibility: 240, color: 60, colour: 60,
    material: 100, dimensions: 100, weight: 60, unit: 30, expiryDate: 30,
    manufacturer: 120, batchNumber: 80, serviceType: 100, duration: 80,
    location: 180, skinType: 80, volume: 60, capacity: 60,
  };
  for (const [key, max] of Object.entries(textLimits)) {
    if (a[key] !== undefined && a[key] !== null && typeof a[key] !== "string") {
      return `${key} must be text`;
    }
    if (typeof a[key] === "string" && a[key].trim().length > max) {
      return `${key} is too long`;
    }
  }
  if (category === "automobiles") {
    const year = Number(a.year);
    if (a.year !== undefined && a.year !== null && a.year !== "" &&
        (!Number.isInteger(year) || year < 1900 || year > new Date().getFullYear() + 1)) {
      return "Enter a valid vehicle year";
    }
    const mileage = Number(a.mileage);
    if (a.mileage !== undefined && a.mileage !== null && a.mileage !== "" &&
        (!Number.isFinite(mileage) || mileage < 0)) {
      return "Mileage must be zero or greater";
    }
    for (const key of ["make", "model"]) {
      if (!clean(a[key], 80)) return `Vehicle ${key} is required`;
    }
    const engineCapacity = Number(a.engineCapacity);
    if (a.engineCapacity !== undefined && a.engineCapacity !== null && a.engineCapacity !== "" &&
        (!Number.isFinite(engineCapacity) || engineCapacity <= 0)) {
      return "Engine capacity must be a positive number";
    }
  }
  if (category === "fashion" && a.sizes !== undefined) {
    if (!Array.isArray(a.sizes) || a.sizes.length > 40 || a.sizes.some((v) => typeof v !== "string" || clean(v, 30).length === 0)) {
      return "Enter valid available sizes";
    }
  }
  if (category === "electronics" && a.warranty !== undefined && typeof a.warranty !== "string") {
    return "Warranty must be text";
  }
  if (a.expiryDate !== undefined && a.expiryDate !== "" && !/^\d{4}-\d{2}-\d{2}$/.test(a.expiryDate)) {
    return "Expiry date must use YYYY-MM-DD format";
  }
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
    products = await filterProductsForActiveStores(products);
    if (category) products = products.filter((p) => p.category === category);

    if (foodSnap) {
      const foodRows = foodSnap.docs.map((doc) => ({ id: doc.id, ...doc.data() }));
      const ownerUids = [...new Set(foodRows
        .map((item) => clean(item.merchantUid || item.createdBy, 180))
        .filter(Boolean))];
      const profiles = new Map();
      await Promise.all(ownerUids.map(async (uid) => {
        try {
          const [merchantSnap, settingsSnap, storefrontSnap] = await Promise.all([
            db.collection(SELLERS).doc(uid).get(),
            db.collection("foodRestaurantSettings").doc(uid).get(),
            db.collection("merchantStorefronts").where("merchantUid", "==", uid).limit(20).get(),
          ]);
          const merchant = merchantSnap.exists ? merchantSnap.data() || {} : {};
          const settings = settingsSnap.exists ? settingsSnap.data() || {} : {};
          const legacyOwner = clean(process.env.FOOD_MERCHANT_UID, 180) === uid;
          const foodStorefronts = storefrontSnap.docs.filter((doc) => {
            const store = doc.data() || {};
            return !store.category || store.category === "food";
          });
          const approvedStorefronts = foodStorefronts.filter((doc) => {
            const store = doc.data() || {};
            return store.status === "approved" && store.isActive !== false;
          });
          // When a seller has category storefront records, those records are
          // authoritative. Older food-only accounts continue to use the
          // legacy foodMerchants approval record.
          const approved = foodStorefronts.length > 0
            ? approvedStorefronts.length > 0
            : ((merchant.status === "approved" && merchant.isActive !== false &&
                (!merchant.businessCategory || merchant.businessCategory === "food")) || legacyOwner);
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
    if (!requestedId) return fail(res, 400, "Store identifier is required");

    const storefrontSnap = await db.collection("merchantStorefronts").doc(requestedId).get();
    const storefront = storefrontSnap.exists ? storefrontSnap.data() || {} : null;
    const uid = storefront ? clean(storefront.merchantUid, 180) : requestedId;
    const seller = await getApprovedSeller(uid, storefront ? requestedId : "");
    if (!seller) return fail(res, 404, "Store not found");

    const category = seller.category || seller.businessCategory || "food";
    const [storeSnap, productsSnap, foodMenuSnap, foodSettingsSnap] = await Promise.all([
      db.collection(STORES).doc(storefront ? requestedId : uid).get(),
      db.collection(PRODUCTS).where("merchantUid", "==", uid).limit(300).get(),
      category === "food"
        ? db.collection("foodMenu").where("active", "==", true).limit(300).get()
        : Promise.resolve(null),
      category === "food"
        ? db.collection("foodRestaurantSettings").doc(uid).get()
        : Promise.resolve(null),
    ]);

    const store = storeSnap.exists ? storeSnap.data() || {} : {};
    const foodSettings = foodSettingsSnap?.exists ? foodSettingsSnap.data() || {} : {};
    const storeName = clean(
      store.storeName || foodSettings.restaurantName || seller.storeName ||
      seller.businessName || seller.restaurantName || "GiftPay Seller", 120
    );
    const storeDescription = clean(
      store.description || foodSettings.description || seller.description, 1000
    );
    const logoUrl = clean(
      store.logoUrl || foodSettings.logoUrl || seller.logoUrl, 1000
    );
    const coverUrl = clean(
      store.coverUrl || foodSettings.coverUrl || seller.coverUrl, 1000
    );
    const address = clean(store.address || seller.address, 300);
    const phone = clean(store.phone || seller.phone, 30);

    const marketplaceProducts = productsSnap.docs.map(normalizeProduct).filter((product) =>
      product.status === "published" && product.active === true && product.inStock !== false &&
      (storefront
        ? (product.storefrontId === requestedId ||
          (!product.storefrontId && product.category === category))
        : (!product.storefrontId || product.storefrontId === seller.storefrontId))
    ).map((product) => ({
      ...product,
      storeName: clean(product.storeName || storeName, 120),
      storeDescription: clean(product.storeDescription || storeDescription, 1000),
      storeLogoUrl: clean(product.storeLogoUrl || logoUrl, 1000),
    }));

    let foodProducts = [];
    if (foodMenuSnap) {
      const acceptingOrders = foodSettings.acceptingOrders !== false && seller.acceptingOrders !== false;
      if (acceptingOrders) {
        foodProducts = foodMenuSnap.docs
          .map((doc) => ({ id: doc.id, ...doc.data() }))
          .filter((item) => clean(item.merchantUid || item.createdBy, 180) === uid)
          .map((item) => {
            const imageUrl = clean(item.imageUrl || item.image || "", 2000);
            return {
              ...item,
              id: item.id,
              source: "food",
              isFoodMenuItem: true,
              foodMenuItemId: item.id,
              merchantUid: uid,
              category: "food",
              categoryName: "Food & Restaurants",
              subcategory: clean(item.category || "Meals", 80),
              storeName,
              restaurantName: storeName,
              storeDescription,
              storeLogoUrl: logoUrl,
              description: clean(item.description, 1000),
              imageUrl,
              images: imageUrl ? [imageUrl] : [],
              price: Number(item.price || 0),
              inStock: true,
              status: "published",
            };
          });
      }
    }

    const products = [...marketplaceProducts, ...foodProducts].sort((a, b) => {
      const millis = (value) => value && typeof value.toMillis === "function"
        ? value.toMillis()
        : Number(value || 0);
      return millis(b.createdAt) - millis(a.createdAt);
    });

    return res.json({
      status: true,
      store: {
        merchantUid: uid,
        storefrontId: storefront ? requestedId : seller.storefrontId,
        storeName,
        description: storeDescription,
        category,
        logoUrl,
        coverUrl,
        address,
        phone,
        acceptingOrders: foodSettings.acceptingOrders !== false && seller.acceptingOrders !== false,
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
  if (!seller) {
    console.warn("[Marketplace seller products] Access denied", {
      uid: maskedMerchantUid(uid),
      storefrontIdType: storefrontId.startsWith("legacy_") ? "legacy" : storefrontId ? "storefront" : "missing",
    });
    return fail(res, 403, "Approved storefront access required");
  }
  try {
    const snap = await db.collection(PRODUCTS).where("merchantUid", "==", uid).limit(300).get();
    const products = snap.docs.map(normalizeProduct).filter((p) => storefrontId ? (p.storefrontId === storefrontId || (!p.storefrontId && p.category === (seller.category || seller.businessCategory))) : (!p.storefrontId || p.storefrontId === seller.storefrontId)).sort((a, b) => {
      const millis = (v) => v && typeof v.toMillis === "function" ? v.toMillis() : 0;
      return millis(b.createdAt) - millis(a.createdAt);
    });
    console.info("[Marketplace seller products] Loaded", {
      uid: maskedMerchantUid(uid),
      storefrontIdType: storefrontId.startsWith("legacy_") ? "legacy" : storefrontId ? "storefront" : "missing",
      category: String(seller.category || seller.businessCategory || "unknown"),
      productCount: products.length,
    });
    return res.json({ status: true, products });
  } catch (error) {
    console.error("[Marketplace seller products] Load failed", {
      uid: maskedMerchantUid(uid),
      error: String(error?.message || error).slice(0, 240),
    });
    return fail(res, 500, "Unable to load your products");
  }
}

async function getSellerStore(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, "Authentication required");
  const storefrontId = clean(req.query.storefrontId, 180);
  const seller = await getApprovedSeller(uid, storefrontId);
  if (!seller) return fail(res, 403, "Approved storefront access required");
  try {
    const storeRef = db.collection(STORES).doc(storefrontId || uid);
    const storeSnap = await storeRef.get();
    const stored = storeSnap.exists ? storeSnap.data() || {} : {};
    return res.json({
      status: true,
      store: {
        storefrontId: storefrontId || seller.storefrontId || uid,
        storeName: clean(stored.storeName || seller.storeName || seller.businessName || seller.restaurantName || "GiftPay Store", 120),
        description: clean(stored.description ?? seller.description, 1000),
        address: clean(stored.address ?? seller.address, 300),
        phone: clean(stored.phone ?? seller.phone, 30),
        logoUrl: clean(stored.logoUrl ?? seller.logoUrl, 1000),
        coverUrl: clean(stored.coverUrl ?? seller.coverUrl, 1000),
      },
    });
  } catch (error) {
    console.error("Get seller store error:", error.message || error);
    return fail(res, 500, "Unable to load your store profile");
  }
}

async function saveSellerStore(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, "Authentication required");
  const storefrontId = clean(req.body?.storefrontId, 180);
  const seller = await getApprovedSeller(uid, storefrontId);
  if (!seller) return fail(res, 403, "Approved storefront access required");
  const body = req.body || {};
  const storeName = body.storeName === undefined ? undefined : clean(body.storeName, 120);
  if (storeName !== undefined && storeName.length < 2) return fail(res, 400, "Store name must contain at least 2 characters");
  const patch = {
    merchantUid: uid,
    storefrontId: storefrontId || seller.storefrontId || `legacy_${seller.category || seller.businessCategory || "food"}_${uid}`,
    category: seller.category || seller.businessCategory || "food",
    updatedAt: FieldValue.serverTimestamp(),
  };
  for (const [field, max] of [["description", 1000], ["address", 300], ["phone", 30], ["logoUrl", 1000], ["coverUrl", 1000]]) {
    if (body[field] === undefined) continue;
    const value = clean(body[field], max);
    if ((field === "logoUrl" || field === "coverUrl") && value && !validHttpsUrl(value)) {
      return fail(res, 400, "Store image URLs must use HTTPS");
    }
    patch[field] = value;
  }
  if (storeName !== undefined) patch.storeName = storeName;
  try {
    const storeRef = db.collection(STORES).doc(storefrontId || uid);
    const existingStore = await storeRef.get();
    if (!existingStore.exists && patch.storeName === undefined) {
      patch.storeName = clean(seller.storeName || seller.businessName || seller.restaurantName || "GiftPay Store", 120);
    }
    if (!existingStore.exists) patch.createdAt = FieldValue.serverTimestamp();
    await storeRef.set(patch, { merge: true });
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
  const rawImages = req.body?.images === undefined ? [] : req.body.images;
  if (!Array.isArray(rawImages) || rawImages.length > MAX_IMAGES) return fail(res, 400, `A maximum of ${MAX_IMAGES} product images is allowed`);
  const images = rawImages.map((v) => clean(v, 1000)).filter(Boolean);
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
    if (!snap.exists || snap.data()?.merchantUid !== uid ||
        (storefrontId && snap.data()?.storefrontId && snap.data()?.storefrontId !== storefrontId)) {
      return fail(res, 404, "Product not found");
    }
    const existing = snap.data() || {};
    const body = req.body || {};
    const update = { updatedAt: FieldValue.serverTimestamp() };
    if (body.name !== undefined) {
      update.name = clean(body.name, 140);
      if (update.name.length < 2) return fail(res, 400, "Invalid product name");
    }
    if (body.description !== undefined) update.description = clean(body.description, 3000);
    if (body.subcategory !== undefined) update.subcategory = clean(body.subcategory, 100);
    if (body.price !== undefined) {
      update.price = positiveMoney(body.price);
      if (update.price === null) return fail(res, 400, "Invalid product price");
    }
    if (body.active !== undefined) {
      if (typeof body.active !== "boolean") return fail(res, 400, "active must be true or false");
      if (existing.status === "archived" && body.active === true) {
        return fail(res, 409, "Restore this archived listing before activating it");
      }
      update.active = body.active;
    }
    if (body.stockQuantity !== undefined) {
      const n = body.stockQuantity === null || body.stockQuantity === "" ? null : Number(body.stockQuantity);
      if (n !== null && (!Number.isInteger(n) || n < 0 || n > 100000000)) return fail(res, 400, "Invalid stock quantity");
      update.stockQuantity = n;
      update.inStock = n === null ? true : n > 0;
    }
    if (body.images !== undefined) {
      if (!Array.isArray(body.images) || body.images.length > MAX_IMAGES || body.images.some((u) => !validHttpsUrl(clean(u, 1000)))) {
        return fail(res, 400, `Use valid HTTPS image URLs (maximum ${MAX_IMAGES})`);
      }
      update.images = body.images.map((u) => clean(u, 1000));
      update.imageUrl = update.images[0] || "";
    }
    if (body.attributes !== undefined) {
      const category = String(existing.category || "");
      const error = validateCategoryAttributes(category, body.attributes);
      if (error) return fail(res, 400, error);
      update.attributes = body.attributes;
      update.brand = clean(body.attributes.brand || body.attributes.make || "", 80);
    }
    if (body.archived !== undefined) {
      if (typeof body.archived !== "boolean") return fail(res, 400, "archived must be true or false");
      if (body.archived) {
        if (existing.status !== "archived") {
          update.archivedPreviousActive = existing.active !== false;
          update.archivedAt = FieldValue.serverTimestamp();
        }
        update.status = "archived";
        update.active = false;
      } else if (existing.status === "archived") {
        update.status = "published";
        update.active = existing.archivedPreviousActive !== false;
        update.archivedAt = FieldValue.delete();
        update.archivedPreviousActive = FieldValue.delete();
      }
    }
    await ref.update(update);
    return res.json({ status: true, message: body.archived === true ? "Product archived" : body.archived === false ? "Product restored" : "Product updated" });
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
  getSellerProducts, getSellerStore, saveSellerStore, createProduct, updateProduct, uploadProductImage,
};
