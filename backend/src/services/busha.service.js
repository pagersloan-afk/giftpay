const axios = require("axios");

const BASE_URL = (
  process.env.BUSHA_ENV === "production"
    ? "https://api.busha.io"
    : "https://api.sandbox.busha.so"
).replace(/\/+$/, "");

const CUSTOMER_DEBUG = process.env.BUSHA_CUSTOMER_DEBUG === "true";
const CUSTOMER_PATH = "/v1/customers";

// Redact personal and sensitive data in diagnostic logs.
const SENSITIVE_KEY =
  /(authorization|token|secret|password|email|phone|birth|dob|first.?name|last.?name|full.?name|street|address|postal|zip|identity|document|id.?number)/i;

function sanitize(value, key = "") {
  if (SENSITIVE_KEY.test(key)) return "[REDACTED]";

  if (Array.isArray(value)) {
    return value.map((item) => sanitize(item));
  }

  if (value && typeof value === "object") {
    return Object.fromEntries(
      Object.entries(value).map(([childKey, childValue]) => [
        childKey,
        sanitize(childValue, childKey),
      ])
    );
  }

  return value;
}

function config(profileId) {
  const token = process.env.BUSHA_API_TOKEN;

  if (!token || !token.trim()) {
    const error = new Error(
      "Busha API credentials are not configured."
    );
    error.statusCode = 503;
    throw error;
  }

  return {
    baseURL: BASE_URL,
    timeout: 30000,
    headers: {
      Accept: "application/json",
      "Content-Type": "application/json",
      Authorization: `Bearer ${token.trim()}`,
      ...((String(profileId || process.env.BUSHA_PROFILE_ID || "").trim())
        ? {
            "X-BU-PROFILE-ID": String(
              profileId || process.env.BUSHA_PROFILE_ID
            ).trim(),
          }
        : {}),
    },
  };
}

function safeError(error) {
  const status = error.response?.status;
  const payload = error.response?.data;

  const message =
    payload?.error?.message ||
    payload?.message ||
    (status === 401
      ? "Busha rejected the configured credentials."
      : status === 429
      ? "Busha rate limit reached. Please retry shortly."
      : status
      ? `Busha request failed (${status}).`
      : error.message || "Unable to reach Busha.");

  const wrapped = new Error(message);

  wrapped.statusCode =
    status === 400
      ? 400
      : status === 401
      ? 502
      : status === 404
      ? 404
      : status === 429
      ? 429
      : status >= 500
      ? 502
      : error.statusCode || 502;

  wrapped.providerStatus = status;
  wrapped.providerError = payload?.error?.name;

  return wrapped;
}

async function request(method, path, { params, body, profileId } = {}) {
  const isCustomerEndpoint = path === CUSTOMER_PATH;

  try {
    // Log sanitized request only for customer creation.
    if (isCustomerEndpoint && CUSTOMER_DEBUG) {
      console.log("[BUSHA CUSTOMER DEBUG] Request", {
        method: method.toUpperCase(),
        endpoint: path,
        baseURL: BASE_URL,
        payload: sanitize(body),
      });
    }

    const response = await axios.request({
      ...config(profileId),
      method,
      url: path,
      params,
      data: body,
    });

    // Log Busha's successful response.
    if (isCustomerEndpoint && CUSTOMER_DEBUG) {
      console.log(
        "[BUSHA CUSTOMER DEBUG] HTTP status:",
        response.status
      );

      console.log(
        "[BUSHA CUSTOMER DEBUG] Provider response:",
        JSON.stringify(sanitize(response.data), null, 2)
      );
    }

    // Existing public market data debugging.
    if (
      process.env.BUSHA_DEBUG === "true" &&
      ["/v1/currencies", "/v1/pairs"].some(
        (endpoint) => path === endpoint
      )
    ) {
      console.log("[BUSHA DEBUG] Request:", method.toUpperCase(), path);
      console.log("[BUSHA DEBUG] HTTP status:", response.status);
      console.log(
        "[BUSHA DEBUG] Provider response:",
        JSON.stringify(response.data, null, 2)
      );
    }

    return response.data;
  } catch (error) {
    // Log Busha's actual HTTP error/validation response.
    if (isCustomerEndpoint && CUSTOMER_DEBUG) {
  console.error(
    "[BUSHA CUSTOMER DEBUG] Request failed",
    JSON.stringify(
      {
        method: method.toUpperCase(),
        endpoint: path,
        httpStatus: error.response?.status ?? null,
        errorCode: error.code ?? null,
        errorMessage: error.message,
        providerResponse: error.response?.data ?? null,
      },
      null,
      2
    )
  );
}

    // Existing public market data debugging.
    if (
      process.env.BUSHA_DEBUG === "true" &&
      ["/v1/currencies", "/v1/pairs"].some(
        (endpoint) => path === endpoint
      )
    ) {
      console.error("[BUSHA DEBUG] Request:", method.toUpperCase(), path);
      console.error("[BUSHA DEBUG] HTTP status:", error.response?.status);
      console.error(
        "[BUSHA DEBUG] Provider error:",
        JSON.stringify(
          error.response?.data || error.message,
          null,
          2
        )
      );
    }

    throw safeError(error);
  }
}

module.exports = {
  request,

  createCustomer: (body) =>
    request("post", CUSTOMER_PATH, { body }),

  getCustomer: (id) =>
    request("get", `/v1/customers/${encodeURIComponent(id)}`),

  getCurrencies: (params) =>
    request("get", "/v1/currencies", { params }),

  getCurrency: (code, profileId) =>
    request("get", `/v1/currencies/${encodeURIComponent(code)}`, { profileId }),

  getPairs: (params) =>
    request("get", "/v1/pairs", { params }),

  getBalances: (params) =>
    request("get", "/v1/balances", { params }),

  getBalance: (idOrCode) =>
    request("get", `/v1/balances/${encodeURIComponent(idOrCode)}`),

  getQuotes: (params) =>
    request("get", "/v1/quotes", { params }),

  createQuote: (body, profileId) =>
    request("post", "/v1/quotes", { body, profileId }),

  getQuote: (id) =>
    request("get", `/v1/quotes/${encodeURIComponent(id)}`),

  getTransactions: (params) =>
    request("get", "/v1/transactions", { params }),

  getTransaction: (id) =>
    request("get", `/v1/transactions/${encodeURIComponent(id)}`),

  getDepositAddress: (code, profileId) =>
    request("get", `/v1/addresses/${encodeURIComponent(code)}`, { profileId }),

  regenerateDepositAddress: (body, profileId) =>
    request("post", "/v1/addresses/regenerate", { body, profileId }),

  getRecipients: (params) =>
    request("get", "/v1/recipients", { params }),

  createRecipient: (body) =>
    request("post", "/v1/recipients", { body }),

  getRecipient: (id) =>
    request("get", `/v1/recipients/${encodeURIComponent(id)}`),

  deleteRecipient: (id) =>
    request("delete", `/v1/recipients/${encodeURIComponent(id)}`),

  createTransfer: (body, profileId) =>
    request("post", "/v1/transfers", { body, profileId }),

  getTransfer: (id, profileId) =>
    request("get", `/v1/transfers/${encodeURIComponent(id)}`, { profileId }),
};