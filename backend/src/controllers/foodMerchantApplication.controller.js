const admin = require("firebase-admin");

const db = admin.firestore();
const FieldValue = admin.firestore.FieldValue;

const VALID_CATEGORIES = new Set([
  "food", "fashion", "groceries", "electronics", "health_medical",
  "home_living", "beauty", "services", "automobiles",
]);
const CATEGORY_NAMES = {
  food: "Food & Restaurants", fashion: "Fashion & Lifestyle",
  groceries: "Groceries & Supermarket", electronics: "Electronics & Gadgets",
  health_medical: "Health & Medical", home_living: "Home & Living",
  beauty: "Beauty & Personal Care", services: "Services & Professionals",
  automobiles: "Automobiles & Vehicles",
};

function uidOf(req) { return String(req.user?.uid || ""); }
function clean(value, max = 500) { return String(value ?? "").trim().slice(0, max); }
function fail(res, status, message) { return res.status(status).json({ status: false, message }); }
function lengthBetween(value, min, max) { return value.length >= min && value.length <= max; }

function normalizeStorefronts(body) {
  const raw = Array.isArray(body?.storefronts) ? body.storefronts : [{
    category: body?.businessCategory || "food",
    storeName: body?.storeName || body?.businessName || body?.restaurantName,
    regulatoryPermitNumber: body?.regulatoryPermitNumber || body?.foodSafetyPermitNumber,
    description: body?.description,
  }];
  const unique = new Map();
  for (const item of raw) {
    const category = clean(item?.category || item?.businessCategory, 60).toLowerCase();
    const storeName = clean(item?.storeName || item?.businessName || item?.restaurantName, 120);
    if (!VALID_CATEGORIES.has(category)) return { error: "Select a valid category for every storefront." };
    if (!lengthBetween(storeName, 2, 120)) return { error: "Every storefront name must be between 2 and 120 characters." };
    if (unique.has(category)) return { error: `You selected ${CATEGORY_NAMES[category]} more than once. Each merchant account can initially have one storefront per category.` };
    unique.set(category, {
      category, categoryName: CATEGORY_NAMES[category], storeName,
      regulatoryPermitNumber: clean(item?.regulatoryPermitNumber, 120),
      description: clean(item?.description, 1000),
    });
  }
  if (!unique.size || unique.size > VALID_CATEGORIES.size) return { error: "Select at least one valid storefront category." };
  return { storefronts: [...unique.values()] };
}

async function applyForFoodMerchant(req, res) {
  const uid = uidOf(req);
  if (!uid) return fail(res, 401, "Authentication required");

  const legalOwnerName = clean(req.body?.legalOwnerName, 120);
  const sellerType = clean(req.body?.sellerType || "business", 30).toLowerCase();
  const businessType = clean(req.body?.businessType, 40);
  const registrationType = clean(req.body?.registrationType, 40);
  const registrationNumber = clean(req.body?.registrationNumber, 80).toUpperCase();
  const phone = clean(req.body?.phone, 30);
  const businessEmail = clean(req.body?.businessEmail, 254).toLowerCase();
  const address = clean(req.body?.address, 300);
  const storefrontResult = normalizeStorefronts(req.body);
  if (storefrontResult.error) return fail(res, 400, storefrontResult.error);

  if (!lengthBetween(legalOwnerName, 2, 120)) return fail(res, 400, "Enter the owner's full legal name");
  if (!["business", "individual"].includes(sellerType)) return fail(res, 400, "Select business or individual seller");
  if (!["sole_proprietorship", "partnership", "limited_company", "other"].includes(businessType)) return fail(res, 400, "Select a valid business structure");
  if (sellerType === "business" && !["CAC", "government", "other"].includes(registrationType)) return fail(res, 400, "Select the business registration authority");
  if (sellerType === "business" && !lengthBetween(registrationNumber, 3, 80)) return fail(res, 400, "Enter a valid business registration number");
  if (!lengthBetween(phone, 7, 30)) return fail(res, 400, "A valid business phone number is required");
  if (businessEmail && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(businessEmail)) return fail(res, 400, "Enter a valid business email address");
  if (!lengthBetween(address, 5, 300)) return fail(res, 400, "Enter the full physical business address");

  try {
    const accountRef = db.collection("merchantAccounts").doc(uid);
    const accountSnap = await accountRef.get();
    const now = FieldValue.serverTimestamp();
    const [existingApps, legacyFoodSnap] = await Promise.all([
      db.collection("merchantCategoryApplications").where("merchantUid", "==", uid).get(),
      db.collection("foodMerchants").doc(uid).get(),
    ]);
    const existingByCategory = new Map(existingApps.docs.map((d) => [String(d.data()?.category || ""), { id: d.id, ...d.data() }]));
    // Do not let a repeat food application overwrite or deactivate an existing
    // legacy restaurant account that is already pending or approved.
    if (!existingByCategory.has("food") && legacyFoodSnap.exists) {
      const legacyFood = legacyFoodSnap.data() || {};
      if (["pending", "approved"].includes(String(legacyFood.status || ""))) {
        existingByCategory.set("food", { status: legacyFood.status, storeName: legacyFood.storeName || legacyFood.businessName || legacyFood.restaurantName || "Existing Food Store", legacy: true });
      }
    }
    const created = [];
    const skipped = [];
    const batch = db.batch();

    for (const store of storefrontResult.storefronts) {
      const previous = existingByCategory.get(store.category);
      if (previous && ["pending", "approved"].includes(previous.status)) {
        skipped.push({ category: store.category, status: previous.status, storeName: previous.storeName });
        continue;
      }
      const applicationRef = db.collection("merchantCategoryApplications").doc();
      const storefrontRef = db.collection("merchantStorefronts").doc();
      const application = {
        id: applicationRef.id, merchantUid: uid, storefrontId: storefrontRef.id,
        category: store.category, categoryName: store.categoryName, storeName: store.storeName,
        legalOwnerName, sellerType, businessType,
        registrationType: sellerType === "business" ? registrationType : "individual",
        registrationNumber: sellerType === "business" ? registrationNumber : "",
        phone, businessEmail, address,
        regulatoryPermitNumber: store.regulatoryPermitNumber,
        description: store.description,
        status: "pending", appliedAt: now, updatedAt: now,
        verification: { status: "pending", registrationChecked: false, categoryPermitChecked: false, reviewedBy: null, reviewedAt: null, reviewNotes: "" },
      };
      const storefront = {
        id: storefrontRef.id, merchantUid: uid, applicationId: applicationRef.id,
        category: store.category, categoryName: store.categoryName, storeName: store.storeName,
        description: store.description, phone, email: businessEmail, address,
        status: "pending", isActive: false, createdAt: now, updatedAt: now,
      };
      batch.set(applicationRef, application);
      batch.set(storefrontRef, storefront);
      created.push({ applicationId: applicationRef.id, storefrontId: storefrontRef.id, category: store.category, categoryName: store.categoryName, storeName: store.storeName, status: "pending" });
    }

    if (created.length) {
      batch.set(accountRef, {
        uid, legalOwnerName, sellerType, businessType,
        registrationType: sellerType === "business" ? registrationType : "individual",
        registrationNumber: sellerType === "business" ? registrationNumber : "",
        phone, businessEmail, address,
        createdAt: accountSnap.exists ? (accountSnap.data()?.createdAt || now) : now,
        updatedAt: now,
      }, { merge: true });
      await batch.commit();
    }

    // Maintain the original food merchant document as a compatibility bridge.
    // The original food menu, chat, order, and payout modules continue to use it.
    const foodStore = created.find((s) => s.category === "food");
    if (foodStore) {
      await db.collection("foodMerchants").doc(uid).set({
        uid, legalOwnerName, businessName: foodStore.storeName, restaurantName: foodStore.storeName,
        storeName: foodStore.storeName, sellerType, businessCategory: "food", businessType,
        registrationType: sellerType === "business" ? registrationType : "individual",
        registrationNumber: sellerType === "business" ? registrationNumber : "",
        phone, businessEmail, address, description: foodStore.description,
        regulatoryPermitNumber: foodStorefrontPermit(storefrontResult.storefronts),
        foodSafetyPermitNumber: foodStorefrontPermit(storefrontResult.storefronts),
        status: "pending", isActive: false, appliedAt: now, updatedAt: now,
        categoryApplicationId: foodStore.applicationId, storefrontId: foodStore.storefrontId,
        verification: { status: "pending", registrationChecked: false, categoryPermitChecked: false, foodSafetyPermitChecked: false, reviewedBy: null, reviewedAt: null, reviewNotes: "" },
      }, { merge: true });
    }

    if (!created.length && !skipped.length) return fail(res, 409, "No storefront applications were created.");
    return res.status(created.length ? 201 : 200).json({
      status: true, applicationStatus: created.length ? "pending" : (skipped.every((s) => s.status === "approved") ? "approved" : "pending"),
      applications: created, existing: skipped,
      message: created.length
        ? `${created.length} storefront application${created.length === 1 ? "" : "s"} submitted. Each category will be reviewed independently.`
        : "Your selected storefront categories already have pending or approved applications.",
    });
  } catch (err) {
    console.error("Marketplace seller application error:", err.message || err);
    return fail(res, 500, "Unable to submit seller application");
  }
}

function foodStorefrontPermit(stores) {
  return stores.find((s) => s.category === "food")?.regulatoryPermitNumber || "";
}

module.exports = { applyForFoodMerchant };
